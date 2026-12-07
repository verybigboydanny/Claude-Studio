import Foundation
import Observation

/// UI state that belongs to ONE window: what it shows and what it is editing. Source:
/// Docs/UI/app-shell-architecture.md section 2 and Docs/Contracts/04 section 2.
///
/// Data (profiles) is shared across windows; this is deliberately not. Two windows can show
/// different profiles, and one window renaming a profile never changes another's selection.
@MainActor
@Observable
final class WindowState {
    /// The selected sidebar destination.
    var route: SidebarRoute?
    /// Which tab of a profile is shown when `route` is `.profile`.
    var profileTab: ProfileTab = .overview
    /// How the prompt list is arranged.
    var promptViewMode: PromptViewMode = .customOrder
    /// The prompt currently open in the editor, if any.
    var selectedPromptID: PromptID?
    /// The profile whose name is being edited inline in the sidebar, if any.
    var renamingID: ProfileID?

    init(route: SidebarRoute? = nil) {
        self.route = route
    }

    /// The selected profile, if the route points at one.
    var selectedProfileID: ProfileID? {
        if case .profile(let id) = route { return id }
        return nil
    }

    /// The prompt scope currently visible in this window, if any.
    var activePromptScope: PromptScope? {
        switch route {
        case .profile(let id): profileTab == .prompts ? .profile(id) : nil
        case .gallery, .skills, .recentlyDeleted, nil: nil
        }
    }

    /// Keeps the selection valid after the profile list changes.
    ///
    /// Does nothing until the list has actually loaded, so a route restored from the previous launch
    /// is not thrown away just because data has not arrived yet. If the selected profile has
    /// disappeared, selects the first profile (or nothing, if there are none).
    func reconcile(with state: LoadState<[Profile]>) {
        guard case .loaded(let profiles) = state else { return }

        if let id = selectedProfileID, !profiles.contains(where: { $0.id == id }) {
            route = profiles.first.map { .profile($0.id) }
        } else if route == nil {
            route = profiles.first.map { .profile($0.id) }
        }

        if let renaming = renamingID, !profiles.contains(where: { $0.id == renaming }) {
            renamingID = nil
        }
    }
}
