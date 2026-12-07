import AppKit
import UniformTypeIdentifiers

/// The only place the shell talks to AppKit for system services. Small on purpose.
@MainActor
enum SystemActions {
    static func copyToPasteboard(_ string: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(string, forType: .string)
    }

    /// Shows a folder or file in Finder. Read-only: it never opens or reads anything inside it.
    static func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Lets the user pick a file to import.
    static func chooseOpenFile(allowedContentTypes: [UTType], title: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.allowedContentTypes = allowedContentTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Lets the user pick a folder (e.g. an existing Claude profile directory to import).
    static func chooseDirectory(title: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Lets the user pick a destination file to export to.
    static func chooseSaveFile(
        suggestedFileName: String, allowedContentTypes: [UTType], title: String
    ) -> URL? {
        let panel = NSSavePanel()
        panel.title = title
        panel.nameFieldStringValue = suggestedFileName
        panel.allowedContentTypes = allowedContentTypes
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }
}
