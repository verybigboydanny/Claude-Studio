import Foundation

/// Owns the store lock and creates the per-file stores. One instance per process.
///
/// If another Claude Studio process already holds `studio.lock`, this instance is read-only:
/// reads still work, every write throws `.storageUnavailable`, and snapshots carry
/// `StoreWarning.Kind.storeReadOnly` so the UI can disable editing up front.
final class StudioStorage: Sendable {
    let paths: StudioPaths
    let clock: any StudioClock
    let backup: BackupService
    private let lock: StoreLock?

    var isWritable: Bool { lock != nil }

    init(paths: StudioPaths, clock: any StudioClock = SystemClock()) throws {
        self.paths = paths
        self.clock = clock
        self.backup = BackupService(paths: paths, clock: clock)
        self.lock = try StoreLock.tryAcquire(at: paths.lockFile)
        if lock != nil {
            AtomicFileWriter.cleanLeftoverTempFiles(in: paths.studioRoot)
        }
    }

    func makeStore<Payload: Codable & Sendable>(
        fileURL: URL,
        schemaVersion: Int,
        defaultPayload: Payload,
        migrate: (@Sendable (Data, Int) throws -> Payload)? = nil
    ) -> StudioFileStore<Payload> {
        let writable = isWritable
        return StudioFileStore(
            fileURL: fileURL, schemaVersion: schemaVersion, defaultPayload: defaultPayload,
            paths: paths, backup: backup, clock: clock, migrate: migrate,
            isWritable: { writable })
    }

    /// The warning every snapshot carries while this process cannot write.
    var readOnlyWarning: StoreWarning {
        StoreWarning(kind: .storeReadOnly,
                     detail: "Another Claude Studio window or process is using the data store. You can read, but changes cannot be saved.")
    }
}
