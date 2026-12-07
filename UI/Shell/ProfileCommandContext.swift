import Foundation

/// What the menu bar can do for the focused window. Each window publishes one of these through
/// `focusedSceneValue`, because there is one menu bar but many windows and the menu bar must act on
/// the window the user is in. It carries methods and state, not stored closures.
///
/// Every menu action targets the window's selected profile and goes through `ProfileActions`, so
/// the menu, the context menu and the detail pane behave identically.
@MainActor
final class ProfileCommandContext {
    private let actions: ProfileActions

    init(profiles: ProfilesModel, window: WindowState) {
        actions = ProfileActions(profiles: profiles, window: window)
    }

    private var selectedID: ProfileID? { actions.window.selectedProfileID }

    // Availability: read live from the observable model and window state.
    var canRename: Bool { selectedID.map(actions.canRename) ?? false }
    var canRevertName: Bool { selectedID.map(actions.canRevertName) ?? false }
    var canMoveUp: Bool { selectedID.map(actions.canMoveUp) ?? false }
    var canMoveDown: Bool { selectedID.map(actions.canMoveDown) ?? false }
    var canReveal: Bool { selectedID.map(actions.canReveal) ?? false }
    var canCopyName: Bool { selectedID.map(actions.canCopyName) ?? false }
    var canOpen: Bool { selectedID.map(actions.canOpen) ?? false }
    var canQuit: Bool { selectedID.map(actions.canQuit) ?? false }
    var canOpenAll: Bool { actions.canOpenAll }
    var canQuitAll: Bool { actions.canQuitAll }

    func rename() { selectedID.map(actions.startRename) }
    func revertName() { selectedID.map(actions.revertName) }
    func moveUp() { selectedID.map(actions.moveUp) }
    func moveDown() { selectedID.map(actions.moveDown) }
    func revealDataFolder() { selectedID.map(actions.revealDataFolder) }
    func copyName() { selectedID.map(actions.copyName) }
    func open() { selectedID.map(actions.open) }
    func quit() { selectedID.map(actions.quit) }
    func openAll() { actions.openAll() }
    func quitAll() { actions.quitAll() }
    func refresh() { actions.refresh() }
}
