import Foundation
import Testing
#if canImport(StudioApp)
@testable import StudioApp
#elseif canImport(Claude_Studio)
@testable import Claude_Studio
#endif

@Suite("ProfileDiscoveryService")
struct ProfileDiscoveryTests {
    @Test func discoversProfilesWithDefaultFirstThenLauncherNameOrder() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let fixture = ClaudeProfilesFixture(dir)
        try fixture.addDefaultInstance()
        try fixture.addProfile(slug: "webdesign", displayName: "Web Design")
        try fixture.addProfile(slug: "alpha", displayName: "Alpha")

        let result = try fixture.discovery().discover()

        #expect(result.profiles.map(\.id.rawValue) == ["default", "alpha", "webdesign"])
        #expect(result.profiles.map(\.nativeName) == ["Claude (default)", "Claude Alpha", "Claude Web Design"])
        #expect(result.profiles.map(\.kind) == [.defaultInstance, .managed, .managed])
        #expect(result.profiles[2].dataDirectory == fixture.paths.instancesDirectory.appendingPathComponent("webdesign", isDirectory: true))
        #expect(result.profiles[2].launcherURL?.lastPathComponent == "Claude Web Design.app")
        #expect(result.warnings.isEmpty)
    }

    @Test func ignoresManagerAndUnrelatedApps() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let fixture = ClaudeProfilesFixture(dir)
        try fixture.addProfile(slug: "alpha", displayName: "Alpha")
        try fixture.addLauncher(fileName: "Claude Profiles.app", bundleID: "local.claude-profiles.manager", displayName: "Claude Profiles")
        try fixture.addLauncher(fileName: "Other Tool.app", bundleID: "com.example.other", displayName: "Other Tool")
        try fixture.addLauncher(fileName: "NoID.app", bundleID: nil)

        let result = try fixture.discovery().discover()

        #expect(result.profiles.map(\.id.rawValue) == ["alpha"])
        #expect(result.warnings.isEmpty)
    }

    @Test func nativeNameFallsBackToBundleNameThenFileName() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let fixture = ClaudeProfilesFixture(dir)
        try fixture.addLauncher(fileName: "Claude One.app", bundleID: "local.claude-profiles.one", displayName: "  ", bundleName: "Bundle One")
        try fixture.addLauncher(fileName: "Claude Two.app", bundleID: "local.claude-profiles.two")

        let result = try fixture.discovery().discover()

        #expect(result.profiles.map(\.nativeName) == ["Bundle One", "Claude Two"])
    }

    @Test func launcherWithoutDataDirectoryIsStillListedWithoutLocation() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let fixture = ClaudeProfilesFixture(dir)
        try fixture.addProfile(slug: "fresh", displayName: "Fresh", withData: false)

        let result = try fixture.discovery().discover()

        #expect(result.profiles.count == 1)
        #expect(result.profiles[0].dataDirectory == nil)
        #expect(result.profiles[0].lastModified == nil)
    }

    @Test func dataDirectoryWithoutLauncherIsAWarningNotAProfile() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let fixture = ClaudeProfilesFixture(dir)
        try fixture.addProfile(slug: "alpha", displayName: "Alpha")
        try fixture.addDataDirectory(slug: "ghost")
        try fixture.addDataDirectory(slug: ".runtime")

        let result = try fixture.discovery().discover()

        #expect(result.profiles.map(\.id.rawValue) == ["alpha"])
        #expect(result.warnings.map(\.kind) == [.orphanDataDirectory])
        #expect(result.warnings.first?.subject == ProfileID(rawValue: "ghost"))
    }

    @Test func defaultInstanceIsListedOnlyWhenItsDirectoryExists() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let fixture = ClaudeProfilesFixture(dir)
        try fixture.addProfile(slug: "alpha", displayName: "Alpha")

        #expect(try fixture.discovery().discover().profiles.map(\.id.rawValue) == ["alpha"])
        try fixture.addDefaultInstance()
        #expect(try fixture.discovery().discover().profiles.first?.id == .defaultInstance)
    }

    @Test func missingFoldersYieldAnEmptyListWithoutError() throws {
        let dir = try TempDir(); defer { dir.remove() }

        let result = try ClaudeProfilesFixture(dir).discovery().discover()

        #expect(result.profiles.isEmpty)
        #expect(result.warnings.isEmpty)
    }

    @Test func parsesTheActivityLogTolerantly() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let fixture = ClaudeProfilesFixture(dir)
        try fixture.addProfile(slug: "alpha", displayName: "Alpha", activity: [
            "2026-03-01 09:30", "garbage line", "", "2026-03-05 18:45", "2026-03-02 08:00",
        ])

        let profile = try fixture.discovery().discover().profiles[0]

        #expect(profile.openCount == 3)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        #expect(profile.lastOpened == calendar.date(from: DateComponents(year: 2026, month: 3, day: 5, hour: 18, minute: 45)))
    }

    @Test func oversizedActivityLogIsIgnored() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let fixture = ClaudeProfilesFixture(dir)
        try fixture.addProfile(slug: "alpha", displayName: "Alpha")
        let big = Data(repeating: UInt8(ascii: "x"), count: ProfileDiscoveryService.activityLogMaxBytes + 1)
        try big.write(to: fixture.paths.instancesDirectory.appendingPathComponent("alpha/.profile-activity"))

        let profile = try fixture.discovery().discover().profiles[0]

        #expect(profile.openCount == nil)
        #expect(profile.lastOpened == nil)
    }

    @Test func neverNeedsSensitiveFilesInsideAProfileFolder() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let fixture = ClaudeProfilesFixture(dir)
        try fixture.addProfile(slug: "alpha", displayName: "Alpha", activity: ["2026-03-01 09:30"])
        // Invented stand-ins for files Studio must never open. Made unreadable so any read attempt would fail.
        let folder = fixture.paths.instancesDirectory.appendingPathComponent("alpha", isDirectory: true)
        for name in ["config.json", "claude_desktop_config.json", "Cookies"] {
            let file = folder.appendingPathComponent(name)
            try Data("not-a-real-secret".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        }

        let result = try fixture.discovery().discover()

        #expect(result.profiles.count == 1)
        #expect(result.profiles[0].openCount == 1)
        #expect(result.warnings.isEmpty)
    }

    @Test func duplicateSlugKeepsTheFirstLauncherAndWarns() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let fixture = ClaudeProfilesFixture(dir)
        try fixture.addLauncher(fileName: "Claude A.app", bundleID: "local.claude-profiles.same", displayName: "Claude A")
        try fixture.addLauncher(fileName: "Claude B.app", bundleID: "local.claude-profiles.same", displayName: "Claude B")

        let result = try fixture.discovery().discover()

        #expect(result.profiles.map(\.nativeName) == ["Claude A"])
        #expect(result.warnings.map(\.kind) == [.itemSkipped])
    }

    @Test func unusableSlugsAreSkippedWithAWarning() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let fixture = ClaudeProfilesFixture(dir)
        try fixture.addLauncher(fileName: "Claude Bad.app", bundleID: "local.claude-profiles.Bad Slug!", displayName: "Claude Bad")
        try fixture.addLauncher(fileName: "Claude Reserved.app", bundleID: "local.claude-profiles.default", displayName: "Claude Reserved")
        try fixture.addLauncher(fileName: "Claude Empty.app", bundleID: "local.claude-profiles.", displayName: "Claude Empty")

        let result = try fixture.discovery().discover()

        #expect(result.profiles.isEmpty)
        #expect(result.warnings.count == 3)
        #expect(result.warnings.allSatisfy { $0.kind == .itemSkipped })
    }

    @Test func unreadableClaudeLauncherIsSkippedWithAWarning() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let fixture = ClaudeProfilesFixture(dir)
        let launcher = fixture.paths.launchersDirectory.appendingPathComponent("Claude Broken.app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: launcher, withIntermediateDirectories: true)
        try Data("not a plist".utf8).write(to: launcher.appendingPathComponent("Info.plist"))
        try FileManager.default.createDirectory(
            at: fixture.paths.launchersDirectory.appendingPathComponent("Unrelated.app/Contents", isDirectory: true),
            withIntermediateDirectories: true)

        let result = try fixture.discovery().discover()

        #expect(result.profiles.isEmpty)
        #expect(result.warnings.map(\.kind) == [.itemSkipped])
    }

    @Test func fingerprintChangesWhenTheLauncherPathChanges() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let fixture = ClaudeProfilesFixture(dir)
        try fixture.addProfile(slug: "alpha", displayName: "Alpha")
        let first = try fixture.discovery().discover().profiles[0].fingerprint
        #expect(try fixture.discovery().discover().profiles[0].fingerprint == first)

        try fixture.removeLauncher("Claude Alpha.app")
        try fixture.addLauncher(fileName: "Claude Renamed.app", bundleID: "local.claude-profiles.alpha", displayName: "Claude Renamed")

        #expect(try fixture.discovery().discover().profiles[0].fingerprint != first)
    }

    @Test func slugValidation() {
        #expect(ProfileDiscoveryService.isValidSlug("webengineer3"))
        for bad in ["", "default", "Web", "a-b", "a b", "é"] {
            #expect(!ProfileDiscoveryService.isValidSlug(bad), "\(bad)")
        }
    }
}

@Suite("Running process detection")
struct RunningDetectionTests {
    struct FixedListing: ProcessCommandListing {
        let lines: [String]?
        func commandLines() throws -> [String] {
            guard let lines else { throw StudioError.storageUnavailable(underlying: "ps failed") }
            return lines
        }
    }

    private let psLines = [
        "/sbin/launchd",
        "/Applications/Claude.app/Contents/MacOS/Claude --user-data-dir=/Users/x/.claude-instances/webdesign",
        "/Applications/Claude.app/Contents/Frameworks/Claude Helper (GPU).app/Contents/MacOS/Claude Helper (GPU) --type=gpu-process --user-data-dir=/Users/x/.claude-instances/webdesign",
        "/Applications/Claude.app/Contents/MacOS/Claude --user-data-dir=/Users/x/.claude-instances/with space --lang=en",
        "/Applications/Claude.app/Contents/MacOS/Claude",
        "node /Users/x/tool/claude-cli.js --user-data-dir=/Users/x/.claude-instances/alpha",
    ]

    @Test func parsesOnlyClaudeMainProcesses() {
        let processes = ClaudeProcessParser.mainProcesses(in: psLines)

        #expect(processes.map(\.userDataDirectory) == [
            "/Users/x/.claude-instances/webdesign",
            "/Users/x/.claude-instances/with space",
            nil,
        ])
    }

    @Test func matchesProfilesByDataDirectoryAndDefaultByAbsence() {
        let profiles = [
            discovered("default", "Claude (default)", kind: .defaultInstance),
            discovered("webdesign", "Claude Web Design"),
            discovered("alpha", "Claude Alpha"),
            discovered("withspace", "Claude With Space"),
        ].map { profile -> DiscoveredProfile in
            // Point data directories at the paths used in `psLines`.
            let path = profile.id.rawValue == "withspace"
                ? "/Users/x/.claude-instances/with space"
                : "/Users/x/.claude-instances/\(profile.id.rawValue)"
            return DiscoveredProfile(id: profile.id, kind: profile.kind, nativeName: profile.nativeName,
                                     launcherURL: profile.launcherURL, dataDirectory: URL(fileURLWithPath: path),
                                     fingerprint: profile.fingerprint, lastModified: nil, lastOpened: nil, openCount: nil)
        }
        let detector = RunningProfileDetector(listing: FixedListing(lines: psLines))

        let running = detector.runningProfileIDs(among: profiles)

        #expect(running == [.defaultInstance, ProfileID(rawValue: "webdesign"), ProfileID(rawValue: "withspace")])
    }

    @Test func unknownWhenTheProcessListFails() {
        let detector = RunningProfileDetector(listing: FixedListing(lines: nil))

        #expect(detector.runningProfileIDs(among: [discovered("alpha", "A")]) == nil)
    }

    @Test func realProcessListingWorks() throws {
        let lines = try PSProcessListing().commandLines()

        #expect(!lines.isEmpty)
    }
}
