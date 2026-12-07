import Foundation

// Contract types for Studio-managed Skills. Foundation only.

public struct SkillID: Hashable, Codable, Sendable, RawRepresentable {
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

/// A Studio-managed Claude Skill that can be assigned to zero or more specific Claude profiles.
public struct Skill: Identifiable, Hashable, Sendable {
    public let id: SkillID
    /// Validated skill name (`[a-z0-9-]`, 1–64 chars, no reserved words).
    public var name: String
    /// When Claude should use the skill (1–1,024 chars).
    public var description: String
    /// Markdown instructions body of `SKILL.md`.
    public var body: String
    /// Specific Claude profiles this skill is assigned to.
    public var profileIDs: Set<ProfileID>
    public let createdAt: Date
    public let modifiedAt: Date
    public let revision: Revision

    public init(
        id: SkillID,
        name: String,
        description: String,
        body: String,
        profileIDs: Set<ProfileID> = [],
        createdAt: Date,
        modifiedAt: Date,
        revision: Revision
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.body = body
        self.profileIDs = profileIDs
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.revision = revision
    }
}

/// What the UI submits to create or update a Skill.
public struct SkillDraft: Hashable, Sendable {
    public var name: String
    public var description: String
    public var body: String
    public var profileIDs: Set<ProfileID>

    public init(
        name: String,
        description: String,
        body: String = "",
        profileIDs: Set<ProfileID> = []
    ) {
        self.name = name
        self.description = description
        self.body = body
        self.profileIDs = profileIDs
    }
}

public struct SkillSnapshot: Sendable {
    public let skills: [Skill]
    public let warnings: [StoreWarning]

    public init(skills: [Skill], warnings: [StoreWarning] = []) {
        self.skills = skills
        self.warnings = warnings
    }
}
