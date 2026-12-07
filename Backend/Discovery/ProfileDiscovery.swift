import Foundation

// Read-only discovery of Claude Profiles (verified layout, Docs/Contracts/backend-findings.md):
//   launcher wrapper  ~/Applications/Claude <Name>.app   (Info.plist: bundle id local.claude-profiles.<slug>)
//   data directory    ~/.claude-instances/<slug>/
//   default instance  ~/Library/Application Support/Claude
//
// SECURITY: of a profile data directory this code reads ONLY the directory's own dates and the
// single file `.profile-activity` (timestamps). It never opens the OAuth token cache file, the MCP
// configuration file, cookies, storage databases or anything else inside a profile folder.

/// One profile as found on disk, before Studio's own metadata is applied.
struct DiscoveredProfile: Sendable, Equatable {
    let id: ProfileID
    let kind: ProfileKind
    let nativeName: String
    /// The launcher wrapper. `nil` for the default instance.
    let launcherURL: URL?
    /// The data directory. `nil` when a launcher has no data directory yet.
    let dataDirectory: URL?
    /// Launcher path plus data-directory creation date. Detects "same slug, different profile".
    let fingerprint: String
    let lastModified: Date?
    let lastOpened: Date?
    let openCount: Int?
}

struct DiscoveryResult: Sendable, Equatable {
    /// Default instance first, then launchers by file name (case-insensitive), as Claude Profiles lists them.
    let profiles: [DiscoveredProfile]
    let warnings: [StoreWarning]
}

protocol ProfileDiscovering: Sendable {
    func discover() throws -> DiscoveryResult
}

struct ProfileDiscoveryService: ProfileDiscovering {
    static let bundleIdentifierPrefix = "local.claude-profiles."
    static let managerSlug = "manager"
    static let defaultInstanceName = "Claude (default)"
    static let activityLogName = ".profile-activity"
    /// Activity logs are tiny (the manager keeps 50 lines). Anything bigger is ignored.
    static let activityLogMaxBytes = 256 * 1_024

    let paths: StudioPaths
    /// Time zone of the activity log (the launcher writes local time).
    let activityTimeZone: TimeZone
    /// When false (used by `StudioServices.live`), only `BigBoyClaudes` is discovered automatically;
    /// `.claude-instances` / `~/Applications` / default Claude are only scanned on demand for import.
    let includeLegacyClaudeProfiles: Bool

    init(paths: StudioPaths, activityTimeZone: TimeZone = .current, includeLegacyClaudeProfiles: Bool = true) {
        self.paths = paths
        self.activityTimeZone = activityTimeZone
        self.includeLegacyClaudeProfiles = includeLegacyClaudeProfiles
    }

    func discover() throws -> DiscoveryResult {
        var warnings: [StoreWarning] = []
        var profiles: [DiscoveredProfile] = []

        if includeLegacyClaudeProfiles {
            if let defaultProfile = discoverDefaultInstance() {
                profiles.append(defaultProfile)
            }

            let (managed, managedWarnings) = try discoverManagedProfiles()
            profiles.append(contentsOf: managed)
            warnings.append(contentsOf: managedWarnings)
            warnings.append(contentsOf: orphanWarnings(knownSlugs: Set(managed.map(\.id.rawValue))))
        }

        let bigBoy = discoverBigBoyProfiles(excludingSlugs: Set(profiles.map(\.id.rawValue)))
        profiles.append(contentsOf: bigBoy)

        return DiscoveryResult(profiles: profiles, warnings: warnings)
    }

    /// Scans `~/Library/Application Support/Claude`, `~/Applications`, and `~/.claude-instances`
    /// on demand so the user can choose which existing profiles to import into `BigBoyClaudes`.
    func discoverImportableClaudeProfiles() throws -> [DiscoveredProfile] {
        var profiles: [DiscoveredProfile] = []
        if let defaultProfile = discoverDefaultInstance() {
            profiles.append(defaultProfile)
        }
        let (managed, _) = try discoverManagedProfiles()
        profiles.append(contentsOf: managed)
        return profiles
    }

    static let studioProfileMarkerName = ".studio-profile.json"

    private func discoverBigBoyProfiles(excludingSlugs: Set<String>) -> [DiscoveredProfile] {
        let root = paths.bigBoyClaudesDirectory
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .creationDateKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var result: [DiscoveredProfile] = []
        for url in children.sorted(by: { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }) {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .creationDateKey, .contentModificationDateKey])
            guard values?.isDirectory == true else { continue }
            let slug = url.lastPathComponent
            guard Self.isValidSlug(slug), !excludingSlugs.contains(slug) else { continue }

            var nativeName = slug
            let marker = url.appendingPathComponent(Self.studioProfileMarkerName)
            if let data = try? Data(contentsOf: marker),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let name = json["name"] as? String, !name.isEmpty {
                nativeName = name
            }

            let createdAt = values?.creationDate.map { String(Int($0.timeIntervalSince1970)) } ?? "0"
            let fingerprint = "bigboy:\(url.path)|\(createdAt)"
            result.append(DiscoveredProfile(
                id: ProfileID(rawValue: slug),
                kind: .managed,
                nativeName: nativeName,
                launcherURL: nil,
                dataDirectory: url,
                fingerprint: fingerprint,
                lastModified: values?.contentModificationDate,
                lastOpened: nil,
                openCount: nil))
        }
        return result
    }

    // MARK: Default instance

    private func discoverDefaultInstance() -> DiscoveredProfile? {
        let directory = paths.defaultInstanceDirectory
        guard let attributes = directoryAttributes(directory) else { return nil }
        return DiscoveredProfile(
            id: .defaultInstance, kind: .defaultInstance,
            nativeName: Self.defaultInstanceName,
            launcherURL: nil, dataDirectory: directory,
            fingerprint: "default",
            lastModified: attributes.modified, lastOpened: nil, openCount: nil)
    }

    // MARK: Managed profiles

    private func discoverManagedProfiles() throws -> ([DiscoveredProfile], [StoreWarning]) {
        let fm = FileManager.default
        let directory = paths.launchersDirectory
        guard fm.fileExists(atPath: directory.path) else { return ([], []) }

        let names: [String]
        do {
            names = try fm.contentsOfDirectory(atPath: directory.path)
        } catch {
            throw StudioError.from(error, location: directory)
        }

        var profiles: [DiscoveredProfile] = []
        var warnings: [StoreWarning] = []
        var seenSlugs: Set<String> = []

        let launchers = names
            .filter { $0.lowercased().hasSuffix(".app") }
            .sorted { $0.caseInsensitiveCompare($1) == .orderedAscending }

        for fileName in launchers {
            let launcherURL = directory.appendingPathComponent(fileName, isDirectory: true)
            guard let plist = readInfoPlist(of: launcherURL) else {
                // Not necessarily ours (any app may live in ~/Applications); only warn if it
                // looked like a Claude Profiles launcher but could not be read.
                if fileName.hasPrefix("Claude ") {
                    warnings.append(StoreWarning(kind: .itemSkipped,
                        detail: "The launcher \(fileName) could not be read and was skipped."))
                }
                continue
            }
            guard let bundleID = plist["CFBundleIdentifier"] as? String,
                  bundleID.hasPrefix(Self.bundleIdentifierPrefix) else { continue }

            let slug = String(bundleID.dropFirst(Self.bundleIdentifierPrefix.count))
            if slug == Self.managerSlug { continue }
            guard Self.isValidSlug(slug) else {
                warnings.append(StoreWarning(kind: .itemSkipped,
                    detail: "The launcher \(fileName) has an unusable profile identifier and was skipped."))
                continue
            }
            guard seenSlugs.insert(slug).inserted else {
                warnings.append(StoreWarning(kind: .itemSkipped, subject: ProfileID(rawValue: slug),
                    detail: "The launcher \(fileName) uses the same profile identifier as another launcher and was skipped."))
                continue
            }

            let nativeName = Self.nativeName(from: plist, fileName: fileName)
            let dataDirectory = paths.instancesDirectory.appendingPathComponent(slug, isDirectory: true)
            let attributes = directoryAttributes(dataDirectory)
            let activity = attributes == nil ? nil : readActivity(in: dataDirectory)

            profiles.append(DiscoveredProfile(
                id: ProfileID(rawValue: slug), kind: .managed,
                nativeName: nativeName,
                launcherURL: launcherURL,
                dataDirectory: attributes == nil ? nil : dataDirectory,
                fingerprint: Self.fingerprint(launcher: launcherURL, created: attributes?.created),
                lastModified: attributes?.modified,
                lastOpened: activity?.lastOpened,
                openCount: activity?.count))
        }
        return (profiles, warnings)
    }

    /// Data directories with no launcher. Names only; their contents are never opened.
    private func orphanWarnings(knownSlugs: Set<String>) -> [StoreWarning] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: paths.instancesDirectory.path) else { return [] }
        var warnings: [StoreWarning] = []
        for name in names.sorted() where !name.hasPrefix(".") && !knownSlugs.contains(name) {
            var isDirectory: ObjCBool = false
            let url = paths.instancesDirectory.appendingPathComponent(name)
            guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            warnings.append(StoreWarning(kind: .orphanDataDirectory, subject: ProfileID(rawValue: name),
                detail: "The data folder \(name) has no launcher, so it is not listed as a profile."))
        }
        return warnings
    }

    // MARK: Helpers

    static func isValidSlug(_ slug: String) -> Bool {
        guard !slug.isEmpty, slug != ProfileID.defaultInstance.rawValue else { return false }
        return slug.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) }
    }

    static func nativeName(from plist: [String: Any], fileName: String) -> String {
        for key in ["CFBundleDisplayName", "CFBundleName"] {
            if let value = (plist[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                return value
            }
        }
        let stem = (fileName as NSString).deletingPathExtension
        return stem.isEmpty ? fileName : stem
    }

    static func fingerprint(launcher: URL, created: Date?) -> String {
        let stamp = created.map { String(Int($0.timeIntervalSince1970)) } ?? "none"
        return "\(launcher.path)|\(stamp)"
    }

    private func readInfoPlist(of launcher: URL) -> [String: Any]? {
        let plistURL = launcher.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else {
            return nil
        }
        return object as? [String: Any]
    }

    private func directoryAttributes(_ url: URL) -> (created: Date?, modified: Date?)? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue,
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        return (attributes[.creationDate] as? Date, attributes[.modificationDate] as? Date)
    }

    /// The only file read from inside a profile data directory.
    private func readActivity(in dataDirectory: URL) -> (lastOpened: Date?, count: Int)? {
        let url = dataDirectory.appendingPathComponent(Self.activityLogName)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.intValue, size <= Self.activityLogMaxBytes,
              let data = try? Data(contentsOf: url) else { return nil }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = activityTimeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"

        var dates: [Date] = []
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
            if let date = formatter.date(from: line.trimmingCharacters(in: .whitespaces)) {
                dates.append(date)
            }
        }
        return (dates.max(), dates.count)
    }
}
