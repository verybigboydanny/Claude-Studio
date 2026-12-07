import Foundation

/// What the prompt service needs to know about profiles.
struct ProfileDirectorySnapshot: Sendable, Equatable {
    /// Profiles that exist right now.
    var existing: Set<ProfileID>
    /// Last known display name of every profile ever seen (current, missing or pruned).
    var lastKnownNames: [ProfileID: String]
    /// When a missing or pruned profile was first seen missing.
    var missingSince: [ProfileID: Date]
}

protocol ProfileDirectory: Sendable {
    func directorySnapshot() async throws -> ProfileDirectorySnapshot
    /// `.profilesChanged` when the set of profiles (or their names) changes.
    func changes() -> AsyncStream<StoreChange>
}

/// Implements `ProfileStore`: discovery (read-only) plus Studio-owned aliases and order.
/// Never writes to Claude or Claude Profiles data; everything persisted lives in profiles.json.
actor ProfileManagementService: ProfileStore, ProfileDirectory {
    private struct ResolvedState {
        let profiles: [Profile]
        let warnings: [StoreWarning]
        let payload: ProfilesPayload
    }

    private let storage: StudioStorage
    let store: StudioFileStore<ProfilesPayload>
    private let discovery: any ProfileDiscovering
    private let detector: any RunningProfileDetecting
    private let clock: any StudioClock
    private let broadcaster: ChangeBroadcaster
    /// Exposed for tests (idle/ready state); a Sendable reference type, safe to read from anywhere.
    nonisolated let monitor: ProfileChangeMonitor

    init(storage: StudioStorage,
         discovery: any ProfileDiscovering,
         detector: any RunningProfileDetecting = RunningProfileDetector(),
         clock: any StudioClock = SystemClock(),
         monitorConfig: ChangeMonitorConfig = .standard) {
        self.storage = storage
        self.discovery = discovery
        self.detector = detector
        self.clock = clock
        self.store = storage.makeStore(fileURL: storage.paths.profilesFile,
                                       schemaVersion: 1, defaultPayload: ProfilesPayload())

        // Monitoring (directory events plus polling) runs only while somebody is subscribed.
        let broadcaster = ChangeBroadcaster()
        let monitor = ProfileChangeMonitor(
            discovery: discovery, detector: detector,
            directories: [storage.paths.launchersDirectory, storage.paths.instancesDirectory],
            config: monitorConfig, emit: { [weak broadcaster] in broadcaster?.send($0) })
        broadcaster.setLifecycle(onActive: { monitor.start() }, onIdle: { monitor.stop() })
        self.broadcaster = broadcaster
        self.monitor = monitor
    }

    nonisolated var renameBehavior: ProfileRenameBehavior { .studioAlias }

    /// Events: `.profilesChanged` after this process renames or reorders, and when profiles are added,
    /// removed or renamed outside Studio; `.runningStateChanged` when the set of running profiles changes.
    /// Each call returns an independent stream. Monitoring is idle while nobody is subscribed.
    /// The UI treats events as a hint to reload and stays correct if none arrive (doc 03 section 5).
    nonisolated func changes() -> AsyncStream<StoreChange> {
        broadcaster.stream()
    }

    // MARK: ProfileStore

    func profiles() async throws -> ProfileSnapshot {
        let state = try await currentState()
        return ProfileSnapshot(profiles: state.profiles, warnings: state.warnings)
    }

    func openProfile(_ id: ProfileID) async throws {
        let found = try discovery.discover()
        guard let target = found.profiles.first(where: { $0.id == id }) else {
            throw StudioError.notFound
        }
        try detector.launchProfile(target)
        broadcaster.send(.runningStateChanged)
    }

    func openProfiles(_ ids: [ProfileID]) async throws {
        let found = try discovery.discover()
        let running = detector.runningProfileIDs(among: found.profiles) ?? []
        let wanted = Set(ids)
        for profile in found.profiles where wanted.contains(profile.id) && !running.contains(profile.id) {
            try detector.launchProfile(profile)
        }
        broadcaster.send(.runningStateChanged)
    }

    func openAllProfiles() async throws {
        let found = try discovery.discover()
        let running = detector.runningProfileIDs(among: found.profiles) ?? []
        for profile in found.profiles where !running.contains(profile.id) {
            try detector.launchProfile(profile)
        }
        broadcaster.send(.runningStateChanged)
    }

    func quitProfile(_ id: ProfileID) async throws {
        let found = try discovery.discover()
        guard found.profiles.contains(where: { $0.id == id }) else {
            throw StudioError.notFound
        }
        try detector.terminateProfile(id, among: found.profiles)
        broadcaster.send(.runningStateChanged)
    }

    func quitProfiles(_ ids: [ProfileID]) async throws {
        let found = try discovery.discover()
        let wanted = Set(ids)
        for profile in found.profiles where wanted.contains(profile.id) {
            try detector.terminateProfile(profile.id, among: found.profiles)
        }
        broadcaster.send(.runningStateChanged)
    }

    func quitAllProfiles() async throws {
        let found = try discovery.discover()
        for profile in found.profiles {
            try detector.terminateProfile(profile.id, among: found.profiles)
        }
        broadcaster.send(.runningStateChanged)
    }

    func setProfileIcon(_ id: ProfileID, iconName: String?) async throws -> Profile {
        let state = try await currentState()
        guard state.profiles.contains(where: { $0.id == id }) else { throw StudioError.notFound }
        try await store.update { payload in
            guard payload.records[id.rawValue] != nil else { throw StudioError.notFound }
            payload.records[id.rawValue]?.iconName = iconName
        }
        broadcaster.send(.profilesChanged)
        let refreshed = try await currentState()
        guard let updated = refreshed.profiles.first(where: { $0.id == id }) else { throw StudioError.notFound }
        return updated
    }

    func createProfile(name: String, iconName: String?) async throws -> Profile {
        let cleanName = try ProfileNameValidator.normalized(name)
        let state = try await currentState()
        let effectiveKey = ProfileNameValidator.comparisonKey(cleanName)
        if state.profiles.contains(where: {
            ProfileNameValidator.comparisonKey($0.displayName) == effectiveKey
                || ProfileNameValidator.comparisonKey($0.nativeName) == effectiveKey
        }) {
            throw StudioError.nameConflict
        }

        let baseSlug = cleanName.lowercased().filter { ("a"..."z").contains($0) || ("0"..."9").contains($0) }
        var slug = baseSlug.isEmpty ? "profile" : baseSlug
        let existingSlugs = Set(state.profiles.map(\.id.rawValue))
        var suffix = 2
        while existingSlugs.contains(slug) {
            slug = "\(baseSlug.isEmpty ? "profile" : baseSlug)\(suffix)"
            suffix += 1
        }

        let dir = storage.paths.bigBoyClaudesDirectory.appendingPathComponent(slug, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let markerData = try JSONSerialization.data(withJSONObject: ["name": cleanName], options: [.sortedKeys])
            try AtomicFileWriter.write(markerData, to: dir.appendingPathComponent(ProfileDiscoveryService.studioProfileMarkerName))
        } catch {
            throw StudioError.from(error)
        }

        if let iconName {
            _ = try? await store.update { payload in
                payload.records[slug]?.iconName = iconName
            }
        }
        let after = try await currentState()
        if let iconName {
            _ = try? await store.update { payload in
                payload.records[slug]?.iconName = iconName
            }
            let withIcon = try await currentState()
            broadcaster.send(.profilesChanged)
            if let created = withIcon.profiles.first(where: { $0.id.rawValue == slug }) { return created }
        }
        broadcaster.send(.profilesChanged)
        guard let created = after.profiles.first(where: { $0.id.rawValue == slug }) else {
            throw StudioError.notFound
        }
        return created
    }

    func importableProfiles() async throws -> [ImportableProfile] {
        let legacyDiscovery = ProfileDiscoveryService(paths: storage.paths, includeLegacyClaudeProfiles: true)
        let candidates = try legacyDiscovery.discoverImportableClaudeProfiles()
        let existing = try await currentState().profiles
        let existingKeys = Set(existing.map { ProfileNameValidator.comparisonKey($0.nativeName) })
        let existingIDs = Set(existing.map(\.id))

        return candidates.compactMap { candidate in
            guard let dir = candidate.dataDirectory else { return nil }
            let already = existingIDs.contains(candidate.id)
                || existingKeys.contains(ProfileNameValidator.comparisonKey(candidate.nativeName))
            return ImportableProfile(
                id: candidate.id,
                name: candidate.nativeName,
                sourceDirectory: dir,
                alreadyImported: already)
        }
    }

    func importProfile(from sourceDirectory: URL, name: String?) async throws -> Profile {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: sourceDirectory.path, isDirectory: &isDir), isDir.boolValue else {
            throw StudioError.notFound
        }
        let rawName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = (rawName?.isEmpty == false ? rawName! : sourceDirectory.lastPathComponent)
        let cleanName = try ProfileNameValidator.normalized(displayName)

        let state = try await currentState()
        let baseSlug = cleanName.lowercased().filter { ("a"..."z").contains($0) || ("0"..."9").contains($0) }
        var slug = baseSlug.isEmpty ? "imported" : baseSlug
        let existingSlugs = Set(state.profiles.map(\.id.rawValue))
        var suffix = 2
        while existingSlugs.contains(slug) {
            slug = "\(baseSlug.isEmpty ? "imported" : baseSlug)\(suffix)"
            suffix += 1
        }

        let dest = storage.paths.bigBoyClaudesDirectory.appendingPathComponent(slug, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: storage.paths.bigBoyClaudesDirectory, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: sourceDirectory, to: dest)
            let markerData = try JSONSerialization.data(withJSONObject: ["name": cleanName], options: [.sortedKeys])
            try AtomicFileWriter.write(markerData, to: dest.appendingPathComponent(ProfileDiscoveryService.studioProfileMarkerName))
        } catch {
            throw StudioError.from(error)
        }

        let after = try await currentState()
        broadcaster.send(.profilesChanged)
        guard let imported = after.profiles.first(where: { $0.id.rawValue == slug }) else {
            throw StudioError.notFound
        }
        return imported
    }

    func renameProfile(_ id: ProfileID, to newName: String?) async throws -> Profile {
        let state = try await currentState()
        guard let current = state.profiles.first(where: { $0.id == id }) else { throw StudioError.notFound }

        let requested: String? = try newName.map(ProfileNameValidator.normalized)
        let newAlias: String? = (requested == nil || requested == current.nativeName) ? nil : requested
        let currentAlias: String? = current.isAliased ? current.displayName : nil
        if newAlias == currentAlias { return current }

        let nativeName = current.nativeName
        let existingIDs = state.profiles.map(\.id)
        let effectiveWanted = ProfileNameValidator.comparisonKey(newAlias ?? nativeName)

        try await store.update { payload in
            // Authoritative uniqueness check, inside the serialised write.
            for other in existingIDs where other != id {
                guard let record = payload.records[other.rawValue] else { continue }
                if ProfileNameValidator.comparisonKey(record.alias ?? record.nativeName) == effectiveWanted {
                    throw StudioError.nameConflict
                }
            }
            guard var record = payload.records[id.rawValue] else { throw StudioError.notFound }
            record.alias = newAlias
            record.lastKnownName = newAlias ?? record.nativeName
            payload.records[id.rawValue] = record
        }
        broadcaster.send(.profilesChanged)

        guard let updated = try await currentState().profiles.first(where: { $0.id == id }) else {
            throw StudioError.notFound
        }
        return updated
    }

    func setProfileOrder(_ ids: [ProfileID]) async throws {
        let state = try await currentState()
        let currentIDs = state.profiles.map(\.id)
        guard ids.count == currentIDs.count, Set(ids) == Set(currentIDs) else {
            throw StudioError.orderMismatch
        }
        let chosen = ids.map(\.rawValue)
        let chosenSet = Set(chosen)

        try await store.update { payload in
            // Profiles missing inside their grace period keep a place at the end.
            payload.order = chosen + payload.order.filter { !chosenSet.contains($0) }
        }
        broadcaster.send(.profilesChanged)
    }

    // MARK: Lookups for the prompt service

    func directorySnapshot() async throws -> ProfileDirectorySnapshot {
        let state = try await currentState()
        var names: [ProfileID: String] = [:]
        var missing: [ProfileID: Date] = [:]
        for (key, name) in state.payload.retiredProfileNames { names[ProfileID(rawValue: key)] = name }
        for (key, since) in state.payload.retiredMissingSince ?? [:] { missing[ProfileID(rawValue: key)] = since }
        for (key, record) in state.payload.records {
            names[ProfileID(rawValue: key)] = record.lastKnownName
            if let since = record.missingSince { missing[ProfileID(rawValue: key)] = since }
        }
        return ProfileDirectorySnapshot(existing: Set(state.profiles.map(\.id)), lastKnownNames: names, missingSince: missing)
    }

    /// Ids of profiles that exist right now.
    func existingProfileIDs() async throws -> Set<ProfileID> {
        Set(try await currentState().profiles.map(\.id))
    }

    /// Last known display name for any profile, current, missing or pruned.
    func lastKnownName(for id: ProfileID) async throws -> String? {
        let payload = try await store.load().payload
        return payload.records[id.rawValue]?.lastKnownName ?? payload.retiredProfileNames[id.rawValue]
    }

    // MARK: Internals

    private func currentState() async throws -> ResolvedState {
        let found: DiscoveryResult
        do {
            found = try discovery.discover()
        } catch {
            throw StudioError.from(error)
        }
        let now = clock.now()

        let loaded = try await store.load()
        var warnings = found.warnings + loaded.warnings
        if !loaded.warnings.isEmpty, loaded.revision == 0 {
            warnings.append(StoreWarning(kind: .orderReset,
                detail: "The saved profile names and order could not be read and were reset."))
        }

        var payload = loaded.payload
        warnings += ProfileReconciler.apply(to: &payload, discovered: found.profiles, now: now)

        if payload != loaded.payload {
            if storage.isWritable {
                let discovered = found.profiles
                do {
                    let updated = try await store.update { stored in
                        ProfileReconciler.apply(to: &stored, discovered: discovered, now: now)
                    }
                    payload = updated.payload
                } catch {
                    let message = (error as? StudioError).map { String(describing: $0) } ?? error.localizedDescription
                    warnings.append(StoreWarning(kind: .other,
                        detail: "Claude Studio could not save its profile metadata (\(message)). Showing what was found."))
                }
            }
        }
        if !storage.isWritable { warnings.append(storage.readOnlyWarning) }

        let running = detector.runningProfileIDs(among: found.profiles)
        let resources = detector.resourceUsage(among: found.profiles)
        let byID = Dictionary(uniqueKeysWithValues: found.profiles.map { ($0.id, $0) })
        let profiles: [Profile] = ProfileReconciler.orderedIDs(payload: payload, discovered: found.profiles).compactMap { id in
            guard let discovered = byID[id], let record = payload.records[id.rawValue] else { return nil }
            let alias = record.alias
            let isAliased = alias != nil && alias != discovered.nativeName
            return Profile(
                id: id, kind: discovered.kind,
                displayName: isAliased ? (alias ?? discovered.nativeName) : discovered.nativeName,
                nativeName: discovered.nativeName,
                isAliased: isAliased,
                details: ProfileDetails(
                    location: discovered.dataDirectory,
                    lastModified: discovered.lastModified,
                    lastOpened: discovered.lastOpened,
                    openCount: discovered.openCount,
                    isRunning: running.map { $0.contains(id) },
                    resources: resources[id],
                    iconName: record.iconName))
        }
        return ResolvedState(profiles: profiles, warnings: warnings, payload: payload)
    }
}
