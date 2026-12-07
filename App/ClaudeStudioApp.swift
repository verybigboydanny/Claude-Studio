import SwiftUI

/// Application entry point for Claude Studio.
/// Source: Docs/UI/app-shell-architecture.md section 1.
@main
struct ClaudeStudioApp: App {
    @State private var environment = StudioEnvironment()

    var body: some Scene {
        WindowGroup("Claude Studio") {
            content
                .frame(minWidth: 740, minHeight: 480)
                .tint(Color.studioBlurple)
                .task {
                    environment.startIfNeeded()
                }
        }
        .defaultSize(width: 880, height: 580)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
        .commands {
            SidebarCommands()
            ProfileCommands()
            PromptCommands()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch environment.state {
        case .idle:
            LoadingStateView(title: "Starting Claude Studio…")
        case .ready(let profiles, let prompts, let skills):
            RootView(profiles: profiles, prompts: prompts, skills: skills)
        case .failed(let error):
            ErrorStateView(presentation: StudioErrorPresentation(error)) {
                environment.retry()
            }
        }
    }
}
