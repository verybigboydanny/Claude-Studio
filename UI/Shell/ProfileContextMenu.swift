import SwiftUI

/// The right-click menu for a profile row. Every item exists in the Profile menu too, so nothing is
/// reachable only by context menu or hover. Items are disabled, not hidden, when unavailable.
struct ProfileContextMenu: View {
    let profile: Profile
    let actions: ProfileActions

    var body: some View {
        Button("Open") { actions.open(profile.id) }
            .disabled(!actions.canOpen(profile.id))

        Button("Quit") { actions.quit(profile.id) }
            .disabled(!actions.canQuit(profile.id))

        Divider()

        Button("Rename…") { actions.startRename(profile.id) }
            .disabled(!actions.canRename(profile.id))

        Button("Revert to “\(profile.nativeName)”") { actions.revertName(profile.id) }
            .disabled(!actions.canRevertName(profile.id))

        Divider()

        Button("Move Up") { actions.moveUp(profile.id) }
            .disabled(!actions.canMoveUp(profile.id))
        Button("Move Down") { actions.moveDown(profile.id) }
            .disabled(!actions.canMoveDown(profile.id))

        Divider()

        Button("Reveal Data Folder in Finder") { actions.revealDataFolder(profile.id) }
            .disabled(!actions.canReveal(profile.id))
        Button("Copy Name") { actions.copyName(profile.id) }
    }
}
