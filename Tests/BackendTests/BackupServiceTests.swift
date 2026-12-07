import Foundation
import Testing
#if canImport(StudioApp)
@testable import StudioApp
#elseif canImport(Claude_Studio)
@testable import Claude_Studio
#endif

@Suite("BackupService")
struct BackupServiceTests {
    private func makeService(_ dir: TempDir, clock: ManualClock = ManualClock(),
                             retain: Int = 30, protectDays: Int = 7) -> BackupService {
        BackupService(paths: dir.studioPaths, clock: clock, retainCount: retain, protectDays: protectDays)
    }

    private func seedStore(_ dir: TempDir, profiles: String = "P1", prompts: String? = "Q1") throws {
        let paths = dir.studioPaths
        try FileManager.default.createDirectory(at: paths.studioRoot, withIntermediateDirectories: true)
        try Data(profiles.utf8).write(to: paths.profilesFile)
        if let prompts { try Data(prompts.utf8).write(to: paths.promptsFile) }
    }

    @Test func snapshotCopiesOnlyExistingStoreFilesAndNamesFolderWithReason() throws {
        let dir = try TempDir(); defer { dir.remove() }
        try seedStore(dir, prompts: nil)
        let service = makeService(dir)

        let folder = try service.snapshot(reason: .prePurge)

        #expect(folder.lastPathComponent.hasSuffix("-pre-purge"))
        #expect(fileNames(in: folder) == ["profiles.json"])
        #expect(try String(contentsOf: folder.appendingPathComponent("profiles.json"), encoding: .utf8) == "P1")
        // Originals untouched.
        #expect(try String(contentsOf: dir.studioPaths.profilesFile, encoding: .utf8) == "P1")
    }

    @Test func sameSecondSnapshotsGetDistinctFolders() throws {
        let dir = try TempDir(); defer { dir.remove() }
        try seedStore(dir)
        let service = makeService(dir)

        let first = try service.snapshot(reason: .preImport)
        let second = try service.snapshot(reason: .preImport)

        #expect(first != second)
        #expect(service.snapshots().count == 2)
    }

    @Test func snapshotsAreListedNewestFirst() throws {
        let dir = try TempDir(); defer { dir.remove() }
        try seedStore(dir)
        let clock = ManualClock()
        let service = makeService(dir, clock: clock)

        let older = try service.snapshot(reason: .daily)
        clock.advance(3_600)
        let newer = try service.snapshot(reason: .daily)

        #expect(service.snapshots().map(\.url.lastPathComponent) == [newer.lastPathComponent, older.lastPathComponent])
    }

    @Test func retentionKeepsNewestThirtyOnceOlderThanProtectionWindow() throws {
        let dir = try TempDir(); defer { dir.remove() }
        try seedStore(dir)
        let clock = ManualClock()
        let service = makeService(dir, clock: clock)

        for _ in 0..<40 {
            try service.snapshot(reason: .daily)
            clock.advance(86_400)
        }

        #expect(service.snapshots().count == 30)
    }

    @Test func retentionNeverPrunesSnapshotsYoungerThanProtectionWindow() throws {
        let dir = try TempDir(); defer { dir.remove() }
        try seedStore(dir)
        let clock = ManualClock()
        let service = makeService(dir, clock: clock)

        for _ in 0..<40 {
            try service.snapshot(reason: .daily)
            clock.advance(60)
        }

        #expect(service.snapshots().count == 40)
    }

    @Test func retentionKeepsNewestPreMigrationSnapshotEvenWhenOld() throws {
        let dir = try TempDir(); defer { dir.remove() }
        try seedStore(dir)
        let clock = ManualClock()
        let service = makeService(dir, clock: clock)

        let migration = try service.snapshot(reason: .preMigration)
        for _ in 0..<35 {
            clock.advance(86_400)
            try service.snapshot(reason: .daily)
        }

        #expect(FileManager.default.fileExists(atPath: migration.path))
        #expect(service.snapshots().count == 31)
    }

    @Test func pruneLeavesUnknownFoldersAlone() throws {
        let dir = try TempDir(); defer { dir.remove() }
        try seedStore(dir)
        let clock = ManualClock()
        let service = makeService(dir, clock: clock, retain: 2)
        let notes = dir.studioPaths.backupsDirectory.appendingPathComponent("my-notes", isDirectory: true)
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)

        for _ in 0..<6 {
            try service.snapshot(reason: .daily)
            clock.advance(86_400 * 10)
        }

        #expect(FileManager.default.fileExists(atPath: notes.path))
        #expect(service.snapshots().count == 2)
    }

    @Test func failedSnapshotThrowsBackupFailed() throws {
        let dir = try TempDir(); defer { dir.remove() }
        try seedStore(dir)
        let backups = dir.studioPaths.backupsDirectory
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: backups.path)
        let service = makeService(dir)

        let error = capturedError { try service.snapshot(reason: .prePurge) }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: backups.path)

        guard case .backupFailed = error else {
            Issue.record("expected backupFailed, got \(String(describing: error))")
            return
        }
    }

    @Test func latestValidCopySkipsInvalidNewerCopies() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let clock = ManualClock()
        let service = makeService(dir, clock: clock)

        try seedStore(dir, profiles: "GOOD", prompts: nil)
        try service.snapshot(reason: .daily)
        clock.advance(60)
        try seedStore(dir, profiles: "BAD", prompts: nil)
        try service.snapshot(reason: .daily)

        let found = service.latestValidCopy(of: "profiles.json") { String(decoding: $0, as: UTF8.self) == "GOOD" }

        #expect(found.map { String(decoding: $0.data, as: UTF8.self) } == "GOOD")
        #expect(service.latestValidCopy(of: "profiles.json") { _ in false } == nil)
        #expect(service.latestValidCopy(of: "missing.json") { _ in true } == nil)
    }
}
