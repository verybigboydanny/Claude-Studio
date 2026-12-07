import Foundation

// Errors, warnings, limits and store protocols.
// Source of truth: Docs/Contracts/03-service-protocols.md (v2.2). Foundation only.

// MARK: - Limits

/// Published limits. UI and backend both read these constants; neither hard-codes numbers.
public enum StudioLimits {
    public static let profileNameMax = 64
    public static let promptTitleMax = 200
    public static let promptSummaryMax = 1_000
    public static let promptCategoryMax = 64
    public static let promptBodyMax = 100_000
    public static let skillNameMax = 64
    public static let skillDescriptionMax = 1_024
    public static let importFileMaxBytes = 10 * 1_024 * 1_024
    public static let importPromptsMax = 1_000
}

// MARK: - Validation reasons

public enum NameRejection: Hashable, Sendable {
    case empty
    case tooLong(max: Int)
    /// Control characters (profile alias) or characters outside `[a-z0-9-]` (skill name).
    case forbiddenCharacters
}

public enum PromptField: Hashable, Sendable { case title, summary, category, body }

public enum PromptRejection: Hashable, Sendable {
    case emptyTitle
    case tooLong(field: PromptField, max: Int)
    /// Title and category: any control character (single line). Summary and body: NUL and C0
    /// controls other than tab and newline. Tab and newline are allowed there, and `\r\n` and
    /// lone `\r` are normalised to `\n` rather than rejected.
    case forbiddenCharacters(field: PromptField)
}

// MARK: - Errors

public enum StudioError: Error, Sendable, Equatable {
    case notFound
    /// Profile aliases and skill names.
    case invalidName(reason: NameRejection)
    case invalidPrompt(reason: PromptRejection)
    case nameConflict
    /// The UI should reload.
    case orderMismatch
    /// Stale write.
    case conflict(currentPrompt: Prompt)
    /// Restoring a prompt whose profile is gone.
    case originalScopeUnavailable
    case permissionDenied(location: URL?)
    /// Studio store or Claude data unreadable.
    case storageUnavailable(underlying: String)
    /// Studio store or import bundle written by a newer version.
    case schemaTooNew(found: Int, supported: Int)
    /// A safety backup could not be made; the operation was aborted.
    case backupFailed(reason: String)
    /// Reserved for any future write that needs a stopped profile.
    case lockedByRunningApp
    /// Import: unreadable, wrong format, too large.
    case unsupportedFormat(reason: String)
    case unknown(message: String)
}

// MARK: - Warnings and changes

/// Recoverable situations that still yield usable data. Shown as a non-blocking banner.
public struct StoreWarning: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// Corrupt order storage reset to default.
        case orderReset
        /// One unreadable prompt or profile skipped.
        case itemSkipped
        /// Data directory with no launcher wrapper.
        case orphanDataDirectory
        /// Same slug, different fingerprint.
        case profileRecycled
        /// Also used when a corrupt Studio file was moved aside and restored from backup.
        case recoveredFromInterruptedOperation
        /// This process could not take the Studio store lock (another Claude Studio instance is
        /// using it), so reads work but every write will fail. Returned with data so the UI can
        /// disable editing up front.
        case storeReadOnly
        case other
    }

    public let kind: Kind
    /// The profile concerned, when there is one.
    public let subject: ProfileID?
    /// Facts for display; never secrets.
    public let detail: String

    public init(kind: Kind, subject: ProfileID? = nil, detail: String) {
        self.kind = kind
        self.subject = subject
        self.detail = detail
    }
}

/// Intentionally coarse: "something changed, reload."
public enum StoreChange: Hashable, Sendable {
    case profilesChanged
    /// Cheap and frequent; lets the sidebar show live state.
    case runningStateChanged
    /// `nil` means unknown scope, reload all.
    case promptsChanged(PromptScope?)
    case trashChanged
    case skillsChanged
}

// MARK: - Protocols

public protocol ProfileStore: Sendable {
    /// Profiles in user-defined order, plus non-fatal warnings. Always rescans the disk.
    func profiles() async throws -> ProfileSnapshot

    /// Sets (or, with nil, removes) the Studio alias and returns the updated profile.
    /// Throws `.invalidName`, `.nameConflict`, `.notFound`.
    func renameProfile(_ id: ProfileID, to newName: String?) async throws -> Profile

    /// Atomically replaces the order. `ids` must be exactly the current profile set
    /// (including the default instance), otherwise throws `.orderMismatch`.
    func setProfileOrder(_ ids: [ProfileID]) async throws

    var renameBehavior: ProfileRenameBehavior { get }

    func setProfileIcon(_ id: ProfileID, iconName: String?) async throws -> Profile
    func createProfile(name: String, iconName: String?) async throws -> Profile
    func importableProfiles() async throws -> [ImportableProfile]
    func importProfile(from sourceDirectory: URL, name: String?) async throws -> Profile

    func openProfile(_ id: ProfileID) async throws
    func openProfiles(_ ids: [ProfileID]) async throws
    func openAllProfiles() async throws
    func quitProfile(_ id: ProfileID) async throws
    func quitProfiles(_ ids: [ProfileID]) async throws
    func quitAllProfiles() async throws

    /// May be an empty stream; the UI then offers manual refresh plus refresh on app activation.
    func changes() -> AsyncStream<StoreChange>
}

public protocol PromptStore: Sendable {
    // Reading
    func prompts(in scope: PromptScope) async throws -> PromptSnapshot
    func trashedPrompts() async throws -> TrashSnapshot

    // Writing
    func createPrompt(_ draft: PromptDraft, in scope: PromptScope) async throws -> Prompt
    func updatePrompt(_ id: PromptID, with draft: PromptDraft, expecting revision: Revision) async throws -> Prompt
    func movePrompt(_ id: PromptID, to scope: PromptScope, expecting revision: Revision) async throws -> Prompt
    func setPromptOrder(_ ids: [PromptID], in scope: PromptScope) async throws

    /// Returns the number of prompts changed.
    func renameCategory(_ name: String, to newName: String?, in scope: PromptScope) async throws -> Int

    // Recoverable deletion
    func deletePrompt(_ id: PromptID) async throws -> TrashedPrompt
    func restorePrompt(_ id: PromptID, to scope: PromptScope?) async throws -> Prompt
    /// Permanent.
    func purgePrompts(_ ids: [PromptID]) async throws

    // Import / export. The caller supplies URLs from the system panels.
    func exportPrompts(_ ids: [PromptID], to destination: URL) async throws
    func importPrompts(from source: URL, into scope: PromptScope) async throws -> ImportReport

    /// Writes a Claude skill zip to `destination` only; never into any Claude or profile folder.
    func exportSkillBundle(_ ids: [PromptID], skill: SkillSpec, to destination: URL) async throws -> SkillExportReport

    func changes() -> AsyncStream<StoreChange>
}

public protocol SkillStore: Sendable {
    func skills() async throws -> SkillSnapshot

    func createSkill(_ draft: SkillDraft) async throws -> Skill
    func updateSkill(_ id: SkillID, with draft: SkillDraft, expecting revision: Revision) async throws -> Skill
    func setSkillProfiles(_ id: SkillID, profiles: Set<ProfileID>) async throws -> Skill
    func deleteSkill(_ id: SkillID) async throws

    /// Writes `<skill.name>.zip` containing `<skill.name>/SKILL.md` to `destination` only.
    func exportSkillZip(_ id: SkillID, to destination: URL) async throws -> SkillExportReport

    /// Writes `<skill.name>.md` (`SKILL.md` with YAML frontmatter) to `destination` only.
    func exportSkillMarkdown(_ id: SkillID, to destination: URL) async throws -> SkillExportReport

    /// Imports a skill from a `.md` (`SKILL.md`) or `.zip` file.
    func importSkill(from source: URL, assignTo profiles: Set<ProfileID>) async throws -> Skill

    func changes() -> AsyncStream<StoreChange>
}
