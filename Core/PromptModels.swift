import Foundation

// Contract types for prompts. Source of truth: Docs/Contracts/02-prompt-model.md and
// 03-service-protocols.md (v2.2). Foundation only.

public struct PromptID: Hashable, Codable, Sendable, RawRepresentable {
    /// Backend-minted, stable, opaque to the UI.
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.rawValue = try container.decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Opaque content hash used for stale-write protection.
public struct Revision: Hashable, Codable, Sendable {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.rawValue = try container.decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public enum PromptScope: Hashable, Codable, Sendable {
    case global
    case profile(ProfileID)
}

public struct Prompt: Identifiable, Hashable, Sendable {
    public let id: PromptID
    /// Changes only through `movePrompt`.
    public let scope: PromptScope
    public var title: String
    /// The "description" in the UI; may be empty. (Named `summary` to avoid `CustomStringConvertible`.)
    public var summary: String
    /// `nil` means uncategorised.
    public var category: String?
    public var body: String
    public let createdAt: Date
    public let modifiedAt: Date
    public let revision: Revision

    public init(id: PromptID, scope: PromptScope, title: String, summary: String, category: String?,
                body: String, createdAt: Date, modifiedAt: Date, revision: Revision) {
        self.id = id
        self.scope = scope
        self.title = title
        self.summary = summary
        self.category = category
        self.body = body
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.revision = revision
    }
}

/// What the UI submits to create or edit. The UI can never forge ids, timestamps, scope or revisions.
public struct PromptDraft: Hashable, Sendable {
    public var title: String
    public var summary: String
    public var category: String?
    public var body: String

    public init(title: String, summary: String = "", category: String? = nil, body: String) {
        self.title = title
        self.summary = summary
        self.category = category
        self.body = body
    }
}

public struct PromptSnapshot: Sendable {
    /// Already in the user's order.
    public let prompts: [Prompt]
    /// Derived from the prompts, sorted.
    public let categories: [String]
    public let warnings: [StoreWarning]

    public init(prompts: [Prompt], categories: [String], warnings: [StoreWarning] = []) {
        self.prompts = prompts
        self.categories = categories
        self.warnings = warnings
    }
}

public struct TrashedPrompt: Identifiable, Hashable, Sendable {
    public var id: PromptID { prompt.id }
    /// As it was, including its original scope.
    public let prompt: Prompt
    public let deletedAt: Date
    /// Last known display name of the profile the prompt belonged to, recorded when it was
    /// deleted. `nil` for global prompts or when the name was not known. Lets the UI say which
    /// profile a prompt came from after that profile was removed.
    public let originalProfileName: String?

    public init(prompt: Prompt, deletedAt: Date, originalProfileName: String? = nil) {
        self.prompt = prompt
        self.deletedAt = deletedAt
        self.originalProfileName = originalProfileName
    }
}

public struct TrashSnapshot: Sendable {
    /// Newest first.
    public let items: [TrashedPrompt]
    public let warnings: [StoreWarning]

    public init(items: [TrashedPrompt], warnings: [StoreWarning] = []) {
        self.items = items
        self.warnings = warnings
    }
}

public struct ImportIssue: Hashable, Sendable {
    public let itemDescription: String
    public let reason: String

    public init(itemDescription: String, reason: String) {
        self.itemDescription = itemDescription
        self.reason = reason
    }
}

public struct ImportReport: Sendable {
    public let added: [Prompt]
    public let skipped: [ImportIssue]
    public let failed: [ImportIssue]

    public init(added: [Prompt], skipped: [ImportIssue], failed: [ImportIssue]) {
        self.added = added
        self.skipped = skipped
        self.failed = failed
    }
}

/// What the user supplies when exporting prompts as a Claude skill.
public struct SkillSpec: Hashable, Sendable {
    /// Becomes the skill folder name and the `name` field. Allowed: `[a-z0-9-]`.
    public var name: String
    /// When Claude should use the skill. Required.
    public var description: String

    public init(name: String, description: String) {
        self.name = name
        self.description = description
    }
}

public struct SkillExportReport: Sendable {
    /// The `.zip` that was written.
    public let destination: URL
    /// Top-level folder inside the zip.
    public let skillFolderName: String
    public let promptCount: Int
    public let byteCount: Int

    public init(destination: URL, skillFolderName: String, promptCount: Int, byteCount: Int) {
        self.destination = destination
        self.skillFolderName = skillFolderName
        self.promptCount = promptCount
        self.byteCount = byteCount
    }
}
