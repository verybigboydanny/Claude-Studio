import SwiftUI

/// The "Profile" menu and the Refresh item in View. Declared on the scene; acts on the focused window
/// through `profileCommands`. Items are disabled, never hidden, when they do not apply (HIG).
///
/// Shortcuts are provisional until they have been checked against system and Finder shortcuts in a
/// running app.
struct ProfileCommands: Commands {
    @FocusedValue(\.profileCommands) private var context

    var body: some Commands {
        CommandMenu("Profile") {
            Button("Open") { context?.open() }
                .disabled(!(context?.canOpen ?? false))

            Button("Quit") { context?.quit() }
                .disabled(!(context?.canQuit ?? false))

            Divider()

            Button("Open All Profiles") { context?.openAll() }
                .disabled(!(context?.canOpenAll ?? false))

            Button("Quit All Profiles") { context?.quitAll() }
                .disabled(!(context?.canQuitAll ?? false))

            Divider()

            Button("Rename…") { context?.rename() }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(!(context?.canRename ?? false))

            Button("Revert Name") { context?.revertName() }
                .disabled(!(context?.canRevertName ?? false))

            Divider()

            Button("Move Up") { context?.moveUp() }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                .disabled(!(context?.canMoveUp ?? false))

            Button("Move Down") { context?.moveDown() }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                .disabled(!(context?.canMoveDown ?? false))

            Divider()

            Button("Reveal Data Folder in Finder") { context?.revealDataFolder() }
                .disabled(!(context?.canReveal ?? false))

            Button("Copy Name") { context?.copyName() }
                .disabled(!(context?.canCopyName ?? false))
        }

        CommandGroup(after: .sidebar) {
            Button("Refresh") { context?.refresh() }
                .keyboardShortcut("r", modifiers: [.command])
                .disabled(context == nil)
        }
    }
}
