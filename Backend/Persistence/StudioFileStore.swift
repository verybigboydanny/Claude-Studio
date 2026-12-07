import Foundation

/// One Studio-owned JSON file with atomic writes, schema checks, migration and recovery.
///
/// - A newer `schemaVersion` than supported throws `.schemaTooNew` and writes nothing.
/// - An older version is migrated by `migrate` after a `pre-migration` snapshot.
/// - An undecodable file is moved to `Quarantine/` (never deleted); the newest valid snapshot
///   copy is restored if there is one, otherwise defaults are used. Either way the result
///   carries a `.recoveredFromInterruptedOperation` warning.
/// - Reads always come from disk, so external changes are seen.
actor StudioFileStore<Payload: Codable & Sendable> {
    struct Loaded: Sendable {
        var payload: Payload
        var revision: Int
        var warnings: [StoreWarning]
    }

    private struct VersionPeek: Decodable {
        let schemaVersion: Int
        let revision: Int?
    }

    private let fileURL: URL
    private let schemaVersion: Int
    private let defaultPayload: Payload
    private let paths: StudioPaths
    private let backup: BackupService
    private let clock: any StudioClock
    private let migrate: (@Sendable (Data, Int) throws -> Payload)?
    private let isWritable: @Sendable () -> Bool

    init(fileURL: URL,
         schemaVersion: Int,
         defaultPayload: Payload,
         paths: StudioPaths,
         backup: BackupService,
         clock: any StudioClock = SystemClock(),
         migrate: (@Sendable (Data, Int) throws -> Payload)? = nil,
         isWritable: @escaping @Sendable () -> Bool = { true }) {
        self.fileURL = fileURL
        self.schemaVersion = schemaVersion
        self.defaultPayload = defaultPayload
        self.paths = paths
        self.backup = backup
        self.clock = clock
        self.migrate = migrate
        self.isWritable = isWritable
    }

    // MARK: Reading

    func load() throws -> Loaded {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return Loaded(payload: defaultPayload, revision: 0, warnings: [])
        }

        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw StudioError.from(error, location: fileURL)
        }

        guard let peek = try? StoreCodec.decode(VersionPeek.self, from: data) else {
            return try recover(corruptData: data)
        }
        if peek.schemaVersion > schemaVersion {
            throw StudioError.schemaTooNew(found: peek.schemaVersion, supported: schemaVersion)
        }
        if peek.schemaVersion < schemaVersion {
            return try migrateOlder(data: data, from: peek.schemaVersion, revision: peek.revision ?? 0)
        }
        guard let envelope = try? StoreCodec.decode(StoreEnvelope<Payload>.self, from: data) else {
            return try recover(corruptData: data)
        }
        return Loaded(payload: envelope.payload, revision: envelope.revision, warnings: [])
    }

    // MARK: Writing

    /// Loads the current content, applies `transform`, and writes the result atomically.
    @discardableResult
    func update(_ transform: (inout Payload) throws -> Void) throws -> Loaded {
        guard isWritable() else {
            throw StudioError.storageUnavailable(
                underlying: "The Studio store is read-only because another Claude Studio instance is using it.")
        }
        var loaded = try load()
        try transform(&loaded.payload)
        loaded.revision += 1
        try write(payload: loaded.payload, revision: loaded.revision)
        return loaded
    }

    /// Removes temporary files left by an interrupted write.
    func cleanLeftoverTempFiles() {
        AtomicFileWriter.cleanLeftoverTempFiles(in: fileURL.deletingLastPathComponent())
    }

    // MARK: Internals

    private func write(payload: Payload, revision: Int) throws {
        let envelope = StoreEnvelope(schemaVersion: schemaVersion, revision: revision,
                                     updatedAt: clock.now(), payload: payload)
        let data: Data
        do {
            data = try StoreCodec.encode(envelope)
        } catch {
            throw StudioError.unknown(message: "Could not encode \(fileURL.lastPathComponent): \(error.localizedDescription)")
        }
        try AtomicFileWriter.write(data, to: fileURL)
    }

    private func migrateOlder(data: Data, from version: Int, revision: Int) throws -> Loaded {
        guard let migrate else {
            throw StudioError.unsupportedFormat(
                reason: "\(fileURL.lastPathComponent) has schema version \(version); no migration to \(schemaVersion) is available.")
        }
        guard isWritable() else {
            throw StudioError.storageUnavailable(
                underlying: "The Studio store needs a migration but is read-only because another Claude Studio instance is using it.")
        }
        try backup.snapshot(reason: .preMigration)
        let payload: Payload
        do {
            payload = try migrate(data, version)
        } catch {
            // The original file is untouched; nothing was written.
            throw StudioError.unsupportedFormat(
                reason: "Migrating \(fileURL.lastPathComponent) from version \(version) failed: \(error.localizedDescription)")
        }
        try write(payload: payload, revision: revision + 1)
        return Loaded(payload: payload, revision: revision + 1, warnings: [])
    }

    private func recover(corruptData: Data) throws -> Loaded {
        let quarantined = try quarantine()
        let name = fileURL.lastPathComponent

        let supported = schemaVersion
        let restored = backup.latestValidCopy(of: name) { data in
            guard let peek = try? StoreCodec.decode(VersionPeek.self, from: data), peek.schemaVersion <= supported else {
                return false
            }
            return (try? StoreCodec.decode(StoreEnvelope<Payload>.self, from: data)) != nil
        }

        if let restored,
           let envelope = try? StoreCodec.decode(StoreEnvelope<Payload>.self, from: restored.data) {
            if isWritable() {
                try AtomicFileWriter.write(restored.data, to: fileURL)
            }
            let warning = StoreWarning(
                kind: .recoveredFromInterruptedOperation,
                detail: "\(name) could not be read. It was moved to Quarantine/\(quarantined.lastPathComponent) and restored from the backup \(restored.snapshot.url.lastPathComponent).")
            return Loaded(payload: envelope.payload, revision: envelope.revision, warnings: [warning])
        }

        let warning = StoreWarning(
            kind: .recoveredFromInterruptedOperation,
            detail: "\(name) could not be read and no valid backup exists. It was moved to Quarantine/\(quarantined.lastPathComponent) and Studio started with defaults.")
        return Loaded(payload: defaultPayload, revision: 0, warnings: [warning])
    }

    /// Moves the unreadable file aside. Never deletes it.
    private func quarantine() throws -> URL {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: paths.quarantineDirectory, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "UTC")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let stem = fileURL.deletingPathExtension().lastPathComponent
            let base = "\(stem).\(formatter.string(from: clock.now()))"
            var target = paths.quarantineDirectory.appendingPathComponent("\(base).json")
            var counter = 2
            while fm.fileExists(atPath: target.path) {
                target = paths.quarantineDirectory.appendingPathComponent("\(base)-\(counter).json")
                counter += 1
            }
            try fm.moveItem(at: fileURL, to: target)
            return target
        } catch {
            // Do not proceed: overwriting the unreadable file could lose data.
            throw StudioError.from(error, location: fileURL)
        }
    }
}
