import Foundation
import Testing
#if canImport(StudioApp)
@testable import StudioApp
#elseif canImport(Claude_Studio)
@testable import Claude_Studio
#endif

@Suite("StudioFileStore")
struct StudioFileStoreTests {
    private func makeStore(
        _ dir: TempDir,
        clock: ManualClock = ManualClock(),
        schemaVersion: Int = 1,
        migrate: (@Sendable (Data, Int) throws -> TestPayload)? = nil,
        isWritable: @escaping @Sendable () -> Bool = { true }
    ) -> (store: StudioFileStore<TestPayload>, backup: BackupService, paths: StudioPaths) {
        let paths = dir.studioPaths
        let backup = BackupService(paths: paths, clock: clock)
        let store = StudioFileStore<TestPayload>(
            fileURL: paths.profilesFile, schemaVersion: schemaVersion,
            defaultPayload: TestPayload(items: []), paths: paths, backup: backup,
            clock: clock, migrate: migrate, isWritable: isWritable)
        return (store, backup, paths)
    }

    private func raw(_ version: Int, revision: Int = 3, items: [String]) -> Data {
        let list = items.map { "\"\($0)\"" }.joined(separator: ",")
        return Data("""
        {"schemaVersion":\(version),"revision":\(revision),"updatedAt":"2026-01-01T00:00:00Z","payload":{"items":[\(list)]}}
        """.utf8)
    }

    // MARK: Basics

    @Test func missingFileYieldsDefaultsWithoutCreatingAnything() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (store, _, paths) = makeStore(dir)

        let loaded = try await store.load()

        #expect(loaded.payload == TestPayload(items: []))
        #expect(loaded.revision == 0)
        #expect(loaded.warnings.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: paths.profilesFile.path))
    }

    @Test func updatePersistsAndIncrementsRevision() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (store, _, _) = makeStore(dir)

        try await store.update { $0.items.append("a") }
        let second = try await store.update { $0.items.append("b") }
        let reloaded = try await store.load()

        #expect(second.revision == 2)
        #expect(reloaded.payload.items == ["a", "b"])
        #expect(reloaded.revision == 2)
    }

    @Test func failedTransformWritesNothing() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (store, _, paths) = makeStore(dir)
        try await store.update { $0.items = ["keep"] }
        let before = try Data(contentsOf: paths.profilesFile)

        struct Boom: Error {}
        await #expect(throws: Boom.self) {
            try await store.update { _ in throw Boom() }
        }

        #expect(try Data(contentsOf: paths.profilesFile) == before)
    }

    @Test func concurrentUpdatesAreSerialised() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (store, _, _) = makeStore(dir)

        await withTaskGroup(of: Void.self) { group in
            for index in 0..<40 {
                group.addTask { _ = try? await store.update { $0.items.append("i\(index)") } }
            }
        }

        let loaded = try await store.load()
        #expect(loaded.payload.items.count == 40)
        #expect(Set(loaded.payload.items).count == 40)
        #expect(loaded.revision == 40)
    }

    @Test func readOnlyStoreRefusesWritesButStillReads() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (writable, _, _) = makeStore(dir)
        try await writable.update { $0.items = ["x"] }
        let (readOnly, _, paths) = makeStore(dir, isWritable: { false })
        let before = try Data(contentsOf: paths.profilesFile)

        let error = await capturedError { try await readOnly.update { $0.items.append("y") } }

        guard case .storageUnavailable = error else {
            Issue.record("expected storageUnavailable, got \(String(describing: error))")
            return
        }
        #expect(try await readOnly.load().payload.items == ["x"])
        #expect(try Data(contentsOf: paths.profilesFile) == before)
    }

    // MARK: Schema versions

    @Test func newerSchemaThrowsAndWritesNothing() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (store, _, paths) = makeStore(dir)
        try FileManager.default.createDirectory(at: paths.studioRoot, withIntermediateDirectories: true)
        let original = raw(99, items: ["future"])
        try original.write(to: paths.profilesFile)

        let loadError = await capturedError { _ = try await store.load() }
        let updateError = await capturedError { try await store.update { $0.items.append("x") } }

        #expect(loadError == .schemaTooNew(found: 99, supported: 1))
        #expect(updateError == .schemaTooNew(found: 99, supported: 1))
        #expect(try Data(contentsOf: paths.profilesFile) == original)
        #expect(!FileManager.default.fileExists(atPath: paths.backupsDirectory.path))
        #expect(!FileManager.default.fileExists(atPath: paths.quarantineDirectory.path))
    }

    @Test func olderSchemaIsMigratedAfterSnapshot() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let migrate: @Sendable (Data, Int) throws -> TestPayload = { data, version in
            let old = try StoreCodec.decode(StoreEnvelope<TestPayload>.self, from: data)
            return TestPayload(items: old.payload.items + ["migrated-from-\(version)"])
        }
        let (store, backup, paths) = makeStore(dir, schemaVersion: 2, migrate: migrate)
        try FileManager.default.createDirectory(at: paths.studioRoot, withIntermediateDirectories: true)
        try raw(1, revision: 4, items: ["x"]).write(to: paths.profilesFile)

        let loaded = try await store.load()

        #expect(loaded.payload.items == ["x", "migrated-from-1"])
        #expect(loaded.revision == 5)
        let snapshots = backup.snapshots()
        #expect(snapshots.count == 1)
        #expect(snapshots[0].reason == "pre-migration")
        // The snapshot holds the pre-migration content.
        let saved = try Data(contentsOf: snapshots[0].url.appendingPathComponent("profiles.json"))
        #expect(saved == raw(1, revision: 4, items: ["x"]))
        // The file on disk is now version 2.
        let onDisk = try StoreCodec.decode(StoreEnvelope<TestPayload>.self, from: Data(contentsOf: paths.profilesFile))
        #expect(onDisk.schemaVersion == 2)
    }

    @Test func failedMigrationLeavesOriginalUntouched() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        struct Nope: Error {}
        let (store, _, paths) = makeStore(dir, schemaVersion: 2, migrate: { _, _ in throw Nope() })
        try FileManager.default.createDirectory(at: paths.studioRoot, withIntermediateDirectories: true)
        let original = raw(1, items: ["x"])
        try original.write(to: paths.profilesFile)

        let error = await capturedError { _ = try await store.load() }

        guard case .unsupportedFormat = error else {
            Issue.record("expected unsupportedFormat, got \(String(describing: error))")
            return
        }
        #expect(try Data(contentsOf: paths.profilesFile) == original)
    }

    @Test func olderSchemaWithoutMigrationIsUnsupported() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (store, _, paths) = makeStore(dir, schemaVersion: 2)
        try FileManager.default.createDirectory(at: paths.studioRoot, withIntermediateDirectories: true)
        let original = raw(1, items: ["x"])
        try original.write(to: paths.profilesFile)

        let error = await capturedError { _ = try await store.load() }

        guard case .unsupportedFormat = error else {
            Issue.record("expected unsupportedFormat, got \(String(describing: error))")
            return
        }
        #expect(try Data(contentsOf: paths.profilesFile) == original)
    }

    // MARK: Corruption and recovery

    @Test func corruptFileWithoutBackupIsQuarantinedAndDefaultsUsed() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (store, _, paths) = makeStore(dir)
        try FileManager.default.createDirectory(at: paths.studioRoot, withIntermediateDirectories: true)
        let garbage = Data("{this is not json".utf8)
        try garbage.write(to: paths.profilesFile)

        let loaded = try await store.load()

        #expect(loaded.payload == TestPayload(items: []))
        #expect(loaded.warnings.map(\.kind) == [.recoveredFromInterruptedOperation])
        let quarantined = fileNames(in: paths.quarantineDirectory)
        #expect(quarantined.count == 1)
        #expect(try Data(contentsOf: paths.quarantineDirectory.appendingPathComponent(quarantined[0])) == garbage)
        #expect(!FileManager.default.fileExists(atPath: paths.profilesFile.path))
    }

    @Test func corruptFileIsRestoredFromNewestValidBackup() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let clock = ManualClock()
        let (store, backup, paths) = makeStore(dir, clock: clock)

        try await store.update { $0.items = ["v1"] }
        try backup.snapshot(reason: .daily)
        clock.advance(60)
        try await store.update { $0.items = ["v2"] }
        try backup.snapshot(reason: .daily)
        // The newest snapshot is itself damaged; the older one is valid.
        let newest = backup.snapshots()[0]
        try Data("damaged".utf8).write(to: newest.url.appendingPathComponent("profiles.json"))
        // Now the live file is damaged too.
        let garbage = Data("}}}".utf8)
        try garbage.write(to: paths.profilesFile)

        let loaded = try await store.load()

        #expect(loaded.payload.items == ["v1"])
        #expect(loaded.warnings.map(\.kind) == [.recoveredFromInterruptedOperation])
        // The live file is valid again and the garbage was kept, not deleted.
        #expect(try await store.load().warnings.isEmpty)
        let quarantined = fileNames(in: paths.quarantineDirectory)
        #expect(try Data(contentsOf: paths.quarantineDirectory.appendingPathComponent(quarantined[0])) == garbage)
    }

    @Test func wrongPayloadShapeCountsAsCorrupt() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (store, _, paths) = makeStore(dir)
        try FileManager.default.createDirectory(at: paths.studioRoot, withIntermediateDirectories: true)
        try Data("""
        {"schemaVersion":1,"revision":1,"updatedAt":"2026-01-01T00:00:00Z","payload":{"items":"not-an-array"}}
        """.utf8).write(to: paths.profilesFile)

        let loaded = try await store.load()

        #expect(loaded.warnings.map(\.kind) == [.recoveredFromInterruptedOperation])
        #expect(fileNames(in: paths.quarantineDirectory).count == 1)
    }

    @Test func quarantineNamesNeverCollide() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (store, _, paths) = makeStore(dir)
        try FileManager.default.createDirectory(at: paths.studioRoot, withIntermediateDirectories: true)

        for text in ["bad-1", "bad-2"] {
            try Data(text.utf8).write(to: paths.profilesFile)
            _ = try await store.load()
        }

        #expect(fileNames(in: paths.quarantineDirectory).count == 2)
    }

    @Test func cleansLeftoverTempFiles() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (store, _, paths) = makeStore(dir)
        try FileManager.default.createDirectory(at: paths.studioRoot, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: paths.studioRoot.appendingPathComponent(".profiles.json.tmp-CRASH"))

        await store.cleanLeftoverTempFiles()

        #expect(fileNames(in: paths.studioRoot).isEmpty)
    }
}
