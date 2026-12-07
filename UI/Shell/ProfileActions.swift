import Foundation

/// Everything a user can do to a profile, in one place, so the sidebar context menu, the detail pane
/// and the menu bar can never disagree about what is allowed.
///
/// A thin layer: it decides availability and routes to `ProfilesModel` (which talks to the store)
/// and `WindowState` (which owns the inline-rename state). No profile creation, duplication or
/// deletion exists, by design (Docs/Contracts/01 section 7).
@MainActor
struct ProfileActions {
    let profiles: ProfilesModel
    let window: WindowState

    // MARK: Availability (menus disable rather than hide)

    func canRename(_ id: ProfileID) -> Bool {
        profiles.canEdit && profiles.profile(for: id) != nil
    }

    func canRevertName(_ id: ProfileID) -> Bool {
        profiles.canEdit && profiles.profile(for: id)?.isAliased == true
    }

    func canMoveUp(_ id: ProfileID) -> Bool { profiles.canMoveUp(id) }
    func canMoveDown(_ id: ProfileID) -> Bool { profiles.canMoveDown(id) }

    func canReveal(_ id: ProfileID) -> Bool {
        profiles.profile(for: id)?.details.location != nil
    }

    func canCopyName(_ id: ProfileID) -> Bool {
        profiles.profile(for: id) != nil
    }

    func canOpen(_ id: ProfileID) -> Bool {
        profiles.profile(for: id)?.details.isRunning != true && profiles.profile(for: id) != nil
    }

    func canQuit(_ id: ProfileID) -> Bool {
        profiles.profile(for: id)?.details.isRunning == true
    }

    var canOpenAll: Bool {
        !profiles.profiles.isEmpty
    }

    var canQuitAll: Bool {
        profiles.profiles.contains { $0.details.isRunning == true }
    }

    // MARK: Actions

    /// Begins inline rename in the sidebar (and selects the profile so the edit is visible).
    func startRename(_ id: ProfileID) {
        guard canRename(id) else { return }
        window.route = .profile(id)
        window.renamingID = id
    }

    func cancelRename() {
        window.renamingID = nil
    }

    /// Ends inline rename and submits the name. The backend decides if it is valid.
    func commitRename(_ id: ProfileID, to name: String) {
        window.renamingID = nil
        Task { await profiles.rename(id, to: name) }
    }

    func revertName(_ id: ProfileID) {
        guard canRevertName(id) else { return }
        Task { await profiles.rename(id, to: nil) }
    }

    func moveUp(_ id: ProfileID) {
        guard canMoveUp(id) else { return }
        Task { await profiles.moveUp(id) }
    }

    func moveDown(_ id: ProfileID) {
        guard canMoveDown(id) else { return }
        Task { await profiles.moveDown(id) }
    }

    func copyName(_ id: ProfileID) {
        guard let profile = profiles.profile(for: id) else { return }
        SystemActions.copyToPasteboard(profile.displayName)
    }

    func revealDataFolder(_ id: ProfileID) {
        guard let location = profiles.profile(for: id)?.details.location else { return }
        SystemActions.revealInFinder(location)
    }

    func refresh() {
        Task { await profiles.refresh(userInitiated: true) }
    }

    func open(_ id: ProfileID) {
        Task { await profiles.open(id) }
    }

    func quit(_ id: ProfileID) {
        Task { await profiles.quit(id) }
    }

    func openAll() {
        Task { await profiles.openAll() }
    }

    func quitAll() {
        Task { await profiles.quitAll() }
    }
}
