import Foundation
import Testing
#if canImport(StudioApp)
@testable import StudioApp
#elseif canImport(Claude_Studio)
@testable import Claude_Studio
#endif

/// Builds a fake Claude Profiles layout (invented names, no real data, nothing resembling secrets)
/// inside a temporary directory.
struct ClaudeProfilesFixture {
    let dir: TempDir
    var paths: StudioPaths { dir.studioPaths }

    init(_ dir: TempDir) { self.dir = dir }

    /// A launcher wrapper `<fileName>` with the given Info.plist values.
    func addLauncher(fileName: String, bundleID: String?, displayName: String? = nil, bundleName: String? = nil) throws {
        let launcher = paths.launchersDirectory.appendingPathComponent(fileName, isDirectory: true)
        let contents = launcher.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        var plist: [String: Any] = [:]
        if let bundleID { plist["CFBundleIdentifier"] = bundleID }
        if let displayName { plist["CFBundleDisplayName"] = displayName }
        if let bundleName { plist["CFBundleName"] = bundleName }
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
    }

    func addDataDirectory(slug: String, activity: [String]? = nil) throws {
        let directory = paths.instancesDirectory.appendingPathComponent(slug, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let activity {
            try Data(activity.joined(separator: "\n").utf8)
                .write(to: directory.appendingPathComponent(".profile-activity"))
        }
    }

    /// Launcher "Claude <displayName>.app" with bundle id local.claude-profiles.<slug> plus a data directory.
    func addProfile(slug: String, displayName: String, withData: Bool = true, activity: [String]? = nil) throws {
        try addLauncher(fileName: "Claude \(displayName).app",
                        bundleID: ProfileDiscoveryService.bundleIdentifierPrefix + slug,
                        displayName: "Claude \(displayName)", bundleName: "Claude \(displayName)")
        if withData { try addDataDirectory(slug: slug, activity: activity) }
    }

    func addDefaultInstance() throws {
        try FileManager.default.createDirectory(at: paths.defaultInstanceDirectory, withIntermediateDirectories: true)
    }

    func removeLauncher(_ fileName: String) throws {
        try FileManager.default.removeItem(at: paths.launchersDirectory.appendingPathComponent(fileName))
    }

    func removeDataDirectory(_ slug: String) throws {
        try FileManager.default.removeItem(at: paths.instancesDirectory.appendingPathComponent(slug))
    }

    func discovery(timeZone: TimeZone = TimeZone(identifier: "UTC")!) -> ProfileDiscoveryService {
        ProfileDiscoveryService(paths: paths, activityTimeZone: timeZone)
    }
}

/// A discovery source whose result tests can change between calls.
final class FakeDiscovery: ProfileDiscovering, @unchecked Sendable {
    private let lock = NSLock()
    private var result: DiscoveryResult

    init(_ result: DiscoveryResult = DiscoveryResult(profiles: [], warnings: [])) { self.result = result }

    func set(_ profiles: [DiscoveredProfile], warnings: [StoreWarning] = []) {
        lock.lock(); defer { lock.unlock() }
        result = DiscoveryResult(profiles: profiles, warnings: warnings)
    }

    func discover() throws -> DiscoveryResult {
        lock.lock(); defer { lock.unlock() }
        return result
    }
}

final class FakeDetector: RunningProfileDetecting, @unchecked Sendable {
    private let lock = NSLock()
    private var running: Set<ProfileID>?

    init(_ running: Set<ProfileID>? = []) { self.running = running }

    func set(_ running: Set<ProfileID>?) {
        lock.lock(); defer { lock.unlock() }
        self.running = running
    }

    func runningProfileIDs(among profiles: [DiscoveredProfile]) -> Set<ProfileID>? {
        lock.lock(); defer { lock.unlock() }
        return running
    }
}

/// Shorthand for discovered profiles in service tests.
func discovered(_ slug: String, _ name: String, fingerprint: String? = nil, kind: ProfileKind = .managed) -> DiscoveredProfile {
    DiscoveredProfile(
        id: ProfileID(rawValue: slug), kind: kind, nativeName: name,
        launcherURL: kind == .managed ? URL(fileURLWithPath: "/fake/Applications/Claude \(name).app") : nil,
        dataDirectory: URL(fileURLWithPath: "/fake/data/\(slug)"),
        fingerprint: fingerprint ?? "fp-\(slug)", lastModified: nil, lastOpened: nil, openCount: nil)
}
