import Foundation

/// Turns a backend `StudioError` into plain language: a title, an explanation and a recovery action.
///
/// The backend supplies facts (reason codes, limits, paths); this type owns all wording, so wording
/// stays consistent and localisable in one place (Docs/Contracts/03 section 4). It never says a
/// prompt was "applied", "synced", "active" or "installed": Studio only stores prompts.
struct StudioErrorPresentation: Equatable {
    /// What the user can do next. The view decides how to offer it.
    enum Recovery: Equatable {
        case none
        /// Try the same operation again.
        case retry
        /// The list changed underneath the UI: reload it.
        case reload
        /// A stale write: offer Keep mine, Take theirs, or Copy mine.
        case resolveConflict
        /// Restoring a prompt whose profile is gone: ask for a target scope.
        case chooseScope
    }

    /// Which kind of name a `.invalidName` error refers to.
    enum NameKind {
        case profileAlias
        case skillName
    }

    let title: String
    let message: String
    let recovery: Recovery

    init(_ error: StudioError, nameKind: NameKind = .profileAlias) {
        switch error {
        case .notFound:
            self.init(
                title: String(localized: "Item not found"),
                message: String(localized: "It may have been removed or changed outside Claude Studio. Reloading shows what is there now."),
                recovery: .reload)

        case .invalidName(let reason):
            self = Self.invalidName(reason, kind: nameKind)

        case .invalidPrompt(let reason):
            self = Self.invalidPrompt(reason)

        case .nameConflict:
            self.init(
                title: String(localized: "That name is already in use"),
                message: String(localized: "Choose a name that no other profile uses."),
                recovery: .none)

        case .orderMismatch:
            self.init(
                title: String(localized: "The list changed"),
                message: String(localized: "Claude Studio reloaded it. Try again."),
                recovery: .reload)

        case .conflict:
            self.init(
                title: String(localized: "This prompt was changed elsewhere"),
                message: String(localized: "A newer version was saved while you were editing. Choose which version to keep."),
                recovery: .resolveConflict)

        case .originalScopeUnavailable:
            self.init(
                title: String(localized: "Its profile is no longer available"),
                message: String(localized: "Restore the prompt to Master Prompts or to another profile instead."),
                recovery: .chooseScope)

        case .permissionDenied(let location):
            let message: String
            if let location {
                message = String(localized: "macOS did not allow Claude Studio to open \(location.path).")
            } else {
                message = String(localized: "macOS did not allow Claude Studio to open a file it needs.")
            }
            self.init(
                title: String(localized: "Claude Studio does not have permission"),
                message: message,
                recovery: .retry)

        case .storageUnavailable(let underlying):
            self.init(
                title: String(localized: "Claude Studio cannot read its data"),
                message: underlying.isEmpty
                    ? String(localized: "The data folder could not be opened.")
                    : String(localized: "The data folder could not be opened. \(underlying)"),
                recovery: .retry)

        case .schemaTooNew(let found, let supported):
            self.init(
                title: String(localized: "This data was saved by a newer version"),
                message: String(localized: "Update Claude Studio to open it. The data is version \(found); this version supports up to \(supported)."),
                recovery: .none)

        case .backupFailed(let reason):
            self.init(
                title: String(localized: "Could not make a safety copy"),
                message: reason.isEmpty
                    ? String(localized: "Nothing was changed.")
                    : String(localized: "Nothing was changed. \(reason)"),
                recovery: .retry)

        case .lockedByRunningApp:
            self.init(
                title: String(localized: "The profile is running"),
                message: String(localized: "Quit the profile in Claude, then try again."),
                recovery: .retry)

        case .unsupportedFormat(let reason):
            self.init(
                title: String(localized: "That file cannot be imported"),
                message: reason.isEmpty
                    ? String(localized: "It is not a Claude Studio prompt file.")
                    : reason,
                recovery: .none)

        case .unknown(let message):
            self.init(
                title: String(localized: "Something went wrong"),
                message: message,
                recovery: .retry)
        }
    }

    private init(title: String, message: String, recovery: Recovery) {
        self.title = title
        self.message = message
        self.recovery = recovery
    }

    /// Shown when an edit is refused because another Claude Studio process owns the store. Same
    /// wording as the read-only warning banner, so the user sees one consistent explanation.
    static var readOnly: StudioErrorPresentation {
        StudioErrorPresentation(
            title: String(localized: "Claude Studio is open elsewhere"),
            message: String(localized: "Editing is turned off here because another copy of Claude Studio is using your data."),
            recovery: .none)
    }

    // MARK: - Validation reasons

    private static func invalidName(_ reason: NameRejection, kind: NameKind) -> StudioErrorPresentation {
        switch reason {
        case .empty:
            return StudioErrorPresentation(
                title: String(localized: "A name is required"),
                message: String(localized: "Type a name to continue."),
                recovery: .none)
        case .tooLong(let max):
            return StudioErrorPresentation(
                title: String(localized: "That name is too long"),
                message: String(localized: "Use \(max) characters or fewer."),
                recovery: .none)
        case .forbiddenCharacters:
            let message: String
            switch kind {
            case .profileAlias:
                message = String(localized: "Remove line breaks and other control characters.")
            case .skillName:
                message = String(localized: "Use only lowercase letters, numbers and hyphens.")
            }
            return StudioErrorPresentation(
                title: String(localized: "That name has characters that are not allowed"),
                message: message,
                recovery: .none)
        }
    }

    private static func invalidPrompt(_ reason: PromptRejection) -> StudioErrorPresentation {
        switch reason {
        case .emptyTitle:
            return StudioErrorPresentation(
                title: String(localized: "A title is required"),
                message: String(localized: "Give the prompt a title to save it."),
                recovery: .none)
        case .tooLong(let field, let max):
            let name = Self.fieldName(field)
            return StudioErrorPresentation(
                title: String(localized: "The \(name) is too long"),
                message: String(localized: "Use \(max) characters or fewer."),
                recovery: .none)
        case .forbiddenCharacters(let field):
            let name = Self.fieldName(field)
            return StudioErrorPresentation(
                title: String(localized: "The \(name) has characters that are not allowed"),
                message: field == .title || field == .category
                    ? String(localized: "Remove line breaks and other control characters.")
                    : String(localized: "Remove unusual control characters. Tabs and line breaks are fine."),
                recovery: .none)
        }
    }

    /// The user-facing name of a prompt field (the UI calls `summary` "Description").
    private static func fieldName(_ field: PromptField) -> String {
        switch field {
        case .title: String(localized: "title")
        case .summary: String(localized: "description")
        case .category: String(localized: "category")
        case .body: String(localized: "text")
        }
    }
}
