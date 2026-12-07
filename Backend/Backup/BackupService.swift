import Foundation

/// Snapshots of Studio's own JSON files. Studio never writes Claude or Claude Profiles data,
/// so profile data needs no backup. A failed snapshot aborts the destructive operation that
/// asked for it (`.backupFailed`); nothing proceeds without a backup.
struct BackupService: Sendable {
    enum Reason: String, Sendable {
        case preMigration = "pre-migration"
        case preImport = "pre-import"
        case prePurge = "pre-purge"
        case preRestore = "pre-restore"
        case daily = "daily"
    }

    struct Snapshot: Equatable, Sendable {
        let url: URL
        let date: Date
        let reason: String
    }

    let paths: StudioPaths
    let clock: any StudioClock
    /// Keep at least this many newest snapshots.
    let retainCount: Int
    /// Never prune a snapshot younger than this many days.
    let protectDays: Int

    init(paths: StudioPaths, clock: any StudioClock = SystemClock(), retainCount: Int = 30, protectDays: Int = 7) {
        self.paths = paths
        self.clock = clock
        self.retainCount = retainCount
        self.protectDays = protectDays
    }

    // MARK: Creating snapshots

    /// Copies the existing Studio store files into a new snapshot folder and returns it.
    /// Prunes old snapshots only after the new one succeeded.
    @discardableResult
    func snapshot(reason: Reason) throws -> URL {
        let fm = FileManager.default
        let folder = uniqueFolder(for: reason)
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
            for source in paths.storeFiles where fm.fileExists(atPath: source.path) {
                try fm.copyItem(at: source, to: folder.appendingPathComponent(source.lastPathComponent))
            }
        } catch {
            try? fm.removeItem(at: folder)
            throw StudioError.backupFailed(reason: error.localizedDescription)
        }
        prune()
        return folder
    }

    // MARK: Reading snapshots

    /// Newest first.
    func snapshots() -> [Snapshot] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: paths.backupsDirectory.path) else { return [] }
        var result: [Snapshot] = []
        for name in names {
            guard let (date, reason) = Self.parse(folderName: name) else { continue }
            result.append(Snapshot(url: paths.backupsDirectory.appendingPathComponent(name, isDirectory: true),
                                   date: date, reason: reason))
        }
        return result.sorted { ($0.date, $0.url.lastPathComponent) > ($1.date, $1.url.lastPathComponent) }
    }

    /// The newest snapshot copy of `fileName` that `validating` accepts, or `nil`.
    func latestValidCopy(of fileName: String, validating: (Data) -> Bool) -> (data: Data, snapshot: Snapshot)? {
        for snapshot in snapshots() {
            let url = snapshot.url.appendingPathComponent(fileName)
            if let data = try? Data(contentsOf: url), validating(data) {
                return (data, snapshot)
            }
        }
        return nil
    }

    // MARK: Retention

    /// Keeps the newest `retainCount`, anything younger than `protectDays`, and the newest
    /// `pre-migration` snapshot. Only folders that match the snapshot naming pattern are ever
    /// deleted; unknown entries are left alone.
    func prune() {
        let all = snapshots()
        guard all.count > retainCount else { return }
        let now = clock.now()
        let protectSeconds = TimeInterval(protectDays) * 86_400
        let newestMigration = all.first { $0.reason.hasPrefix(Reason.preMigration.rawValue) }

        for (index, snapshot) in all.enumerated() {
            if index < retainCount { continue }
            if now.timeIntervalSince(snapshot.date) < protectSeconds { continue }
            if snapshot == newestMigration { continue }
            try? FileManager.default.removeItem(at: snapshot.url)
        }
    }

    // MARK: Naming

    private static let formatLength = 15 // yyyyMMdd-HHmmss

    private static func formatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }

    private func uniqueFolder(for reason: Reason) -> URL {
        let stamp = Self.formatter().string(from: clock.now())
        let base = "\(stamp)-\(reason.rawValue)"
        var candidate = paths.backupsDirectory.appendingPathComponent(base, isDirectory: true)
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = paths.backupsDirectory.appendingPathComponent("\(base)-\(counter)", isDirectory: true)
            counter += 1
        }
        return candidate
    }

    private static func parse(folderName: String) -> (Date, String)? {
        guard folderName.count > formatLength + 1 else { return nil }
        let stamp = String(folderName.prefix(formatLength))
        let rest = folderName.dropFirst(formatLength)
        guard rest.first == "-", let date = formatter().date(from: stamp) else { return nil }
        let reason = String(rest.dropFirst())
        guard !reason.isEmpty else { return nil }
        return (date, reason)
    }
}
