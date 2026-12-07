import Foundation

/// Every location the backend touches, injected so tests run on temporary directories
/// and never touch real user data.
public struct StudioPaths: Sendable {
    /// Studio's own store (the only place Studio writes besides user-chosen export destinations).
    public let studioRoot: URL
    /// Where Claude Profiles keeps launcher wrappers (read-only for Studio).
    public let launchersDirectory: URL
    /// Where Claude Profiles keeps profile data directories (read-only for Studio).
    public let instancesDirectory: URL
    /// The plain Claude Desktop data directory (read-only for Studio).
    public let defaultInstanceDirectory: URL
    /// Studio-managed profiles folder (`~/BigBoyClaudes`).
    public let bigBoyClaudesDirectory: URL

    public init(
        studioRoot: URL,
        launchersDirectory: URL,
        instancesDirectory: URL,
        defaultInstanceDirectory: URL,
        bigBoyClaudesDirectory: URL? = nil
    ) {
        self.studioRoot = studioRoot
        self.launchersDirectory = launchersDirectory
        self.instancesDirectory = instancesDirectory
        self.defaultInstanceDirectory = defaultInstanceDirectory
        self.bigBoyClaudesDirectory = bigBoyClaudesDirectory
            ?? studioRoot.appendingPathComponent("BigBoyClaudes", isDirectory: true)
    }

    /// Production locations under the given home directory.
    public static func standard(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> StudioPaths {
        let support = home.appendingPathComponent("Library/Application Support", isDirectory: true)
        return StudioPaths(
            studioRoot: support.appendingPathComponent("Claude Studio", isDirectory: true),
            launchersDirectory: home.appendingPathComponent("Applications", isDirectory: true),
            instancesDirectory: home.appendingPathComponent(".claude-instances", isDirectory: true),
            defaultInstanceDirectory: support.appendingPathComponent("Claude", isDirectory: true),
            bigBoyClaudesDirectory: home.appendingPathComponent("BigBoyClaudes", isDirectory: true)
        )
    }

    // Studio-owned files
    public var profilesFile: URL { studioRoot.appendingPathComponent("profiles.json") }
    public var promptsFile: URL { studioRoot.appendingPathComponent("prompts.json") }
    public var skillsFile: URL { studioRoot.appendingPathComponent("skills.json") }
    public var preferencesFile: URL { studioRoot.appendingPathComponent("preferences.json") }
    public var backupsDirectory: URL { studioRoot.appendingPathComponent("Backups", isDirectory: true) }
    public var quarantineDirectory: URL { studioRoot.appendingPathComponent("Quarantine", isDirectory: true) }
    public var lockFile: URL { studioRoot.appendingPathComponent("studio.lock") }

    /// The Studio-owned JSON files that snapshots cover.
    public var storeFiles: [URL] { [profilesFile, promptsFile, skillsFile, preferencesFile] }
}

/// Injectable time source so retention and timestamps are testable.
public protocol StudioClock: Sendable {
    func now() -> Date
}

public struct SystemClock: StudioClock {
    public init() {}
    public func now() -> Date { Date() }
}
