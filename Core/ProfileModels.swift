import Foundation

// Contract types for profiles. Source of truth: Docs/Contracts/01-profile-model-and-ordering.md
// (v1 + backend [B] changes) and 03-service-protocols.md (v2.1). Foundation only.

/// Opaque, stable, persistent identifier for a Claude Desktop profile.
///
/// Backend value: the Claude Profiles slug (`[a-z0-9]+`), or `"default"` for the default
/// instance. The UI must treat it as opaque: never parse it, build one, or derive paths from it.
public struct ProfileID: Hashable, Codable, Sendable, RawRepresentable {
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

    /// The plain Claude Desktop install (no `--user-data-dir`).
    public static let defaultInstance = ProfileID(rawValue: "default")
}

public enum ProfileKind: Hashable, Codable, Sendable {
    /// A Claude Profiles profile: launcher wrapper plus data directory.
    case managed
    /// The plain Claude Desktop install.
    case defaultInstance
}

public struct Profile: Identifiable, Hashable, Sendable {
    public let id: ProfileID
    public let kind: ProfileKind
    /// What Studio shows: the Studio alias if set, otherwise `nativeName`.
    public var displayName: String
    /// The name Claude Profiles / the launcher uses.
    public let nativeName: String
    /// True when `displayName` is a Studio alias.
    public var isAliased: Bool
    public var details: ProfileDetails

    public init(id: ProfileID, kind: ProfileKind, displayName: String, nativeName: String,
                isAliased: Bool, details: ProfileDetails) {
        self.id = id
        self.kind = kind
        self.displayName = displayName
        self.nativeName = nativeName
        self.isAliased = isAliased
        self.details = details
    }
}

/// Resource usage aggregated across a running profile's main and helper processes.
public struct ProfileResourceUsage: Hashable, Sendable {
    public var cpuPercent: Double
    public var memoryBytes: UInt64
    public var processCount: Int

    public init(cpuPercent: Double, memoryBytes: UInt64, processCount: Int) {
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
        self.processCount = processCount
    }
}

/// Read-only facts for the detail pane. Every field is optional; the UI shows only what is present.
public struct ProfileDetails: Hashable, Sendable {
    /// The data directory (a path only; the UI never reads its contents).
    public var location: URL?
    public var lastModified: Date?
    public var lastOpened: Date?
    public var openCount: Int?
    /// Best effort, by process arguments. `nil` means it could not be determined.
    public var isRunning: Bool?
    /// Aggregated CPU and memory usage while running.
    public var resources: ProfileResourceUsage?
    /// Optional Studio-chosen SF Symbol icon name.
    public var iconName: String?

    public init(location: URL? = nil, lastModified: Date? = nil, lastOpened: Date? = nil,
                openCount: Int? = nil, isRunning: Bool? = nil, resources: ProfileResourceUsage? = nil,
                iconName: String? = nil) {
        self.location = location
        self.lastModified = lastModified
        self.lastOpened = lastOpened
        self.openCount = openCount
        self.isRunning = isRunning
        self.resources = resources
        self.iconName = iconName
    }
}

public enum ProfileRenameBehavior: Hashable, Sendable {
    /// Display name is stored only in Claude Studio (decided; the default and, for now, the only mode).
    case studioAlias
    /// Would edit the launcher's plist and file name. Not planned; needs new owner approval.
    case renamesProfile
}

public struct ProfileSnapshot: Sendable {
    /// Already in the user's order.
    public let profiles: [Profile]
    public let warnings: [StoreWarning]

    public init(profiles: [Profile], warnings: [StoreWarning] = []) {
        self.profiles = profiles
        self.warnings = warnings
    }
}

/// An existing Claude or Claude Profiles instance on disk that can be imported into `BigBoyClaudes`.
public struct ImportableProfile: Identifiable, Hashable, Sendable {
    public let id: ProfileID
    public let name: String
    public let sourceDirectory: URL
    public let alreadyImported: Bool

    public init(id: ProfileID, name: String, sourceDirectory: URL, alreadyImported: Bool) {
        self.id = id
        self.name = name
        self.sourceDirectory = sourceDirectory
        self.alreadyImported = alreadyImported
    }
}
