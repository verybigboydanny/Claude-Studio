#if DEBUG
import Foundation

/// Debug-only helper for integration checks: creates a fake Claude Profiles layout (launcher wrappers plus
/// data directories, with invented names and no secrets) inside a TEMPORARY directory.
///
/// Safety: it refuses to write unless every location in `paths` lies inside the system temporary directory,
/// so it can never seed (or touch) the user's real Claude or Claude Profiles folders.
extension StudioServices {
    /// Creates, for each slug, `Claude <Slug>.app` (bundle id `local.claude-profiles.<slug>`) and a data
    /// directory with a small activity log. Optionally creates the default instance directory too.
    static func seedFixtureProfiles(in paths: StudioPaths, slugs: [String], includeDefaultInstance: Bool = true) throws {
        let temporary = realPath(FileManager.default.temporaryDirectory)
        let all = [paths.studioRoot, paths.launchersDirectory, paths.instancesDirectory, paths.defaultInstanceDirectory]
        for location in all where !realPath(location).hasPrefix(temporary + "/") {
            throw StudioError.permissionDenied(location: location)
        }
        for slug in slugs where !ProfileDiscoveryService.isValidSlug(slug) {
            throw StudioError.invalidName(reason: .forbiddenCharacters)
        }

        let fm = FileManager.default
        do {
            if includeDefaultInstance {
                try fm.createDirectory(at: paths.defaultInstanceDirectory, withIntermediateDirectories: true)
            }
            for slug in slugs {
                let name = "Claude \(slug.prefix(1).uppercased() + slug.dropFirst())"
                let contents = paths.launchersDirectory
                    .appendingPathComponent("\(name).app", isDirectory: true)
                    .appendingPathComponent("Contents", isDirectory: true)
                try fm.createDirectory(at: contents, withIntermediateDirectories: true)
                let plist: [String: Any] = [
                    "CFBundleIdentifier": ProfileDiscoveryService.bundleIdentifierPrefix + slug,
                    "CFBundleDisplayName": name,
                    "CFBundleName": name,
                ]
                try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                    .write(to: contents.appendingPathComponent("Info.plist"))

                let data = paths.instancesDirectory.appendingPathComponent(slug, isDirectory: true)
                try fm.createDirectory(at: data, withIntermediateDirectories: true)
                try Data("2026-01-01 09:00\n2026-01-02 10:30\n".utf8)
                    .write(to: data.appendingPathComponent(ProfileDiscoveryService.activityLogName))
            }
        } catch {
            throw StudioError.from(error)
        }
    }

    private static func realPath(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}
#endif
