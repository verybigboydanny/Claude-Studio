import Foundation
import Darwin

// MARK: - Error mapping

extension StudioError {
    /// Translates Foundation and POSIX errors into the contract's closed error type.
    static func from(_ error: Error, location: URL? = nil) -> StudioError {
        if let studio = error as? StudioError { return studio }
        if let cocoa = error as? CocoaError {
            switch cocoa.code {
            case .fileReadNoPermission, .fileWriteNoPermission:
                return .permissionDenied(location: location ?? cocoa.url)
            default:
                return .storageUnavailable(underlying: cocoa.localizedDescription)
            }
        }
        if let posix = error as? POSIXError {
            switch posix.code {
            case .EACCES, .EPERM, .EROFS:
                return .permissionDenied(location: location)
            default:
                return .storageUnavailable(underlying: posix.localizedDescription)
            }
        }
        return .storageUnavailable(underlying: error.localizedDescription)
    }
}

// MARK: - Atomic writes

/// Crash-safe file replacement: write to a temporary file in the same directory, flush it to
/// stable storage, `rename(2)` over the target, then flush the directory. On any failure the
/// temporary file is removed and the original is untouched.
enum AtomicFileWriter {
    private static let tempMarker = ".tmp-"

    /// `permissions` defaults to owner-only (Studio's own store); exports use a more open mode.
    static func write(_ data: Data, to target: URL, permissions: mode_t = 0o600) throws {
        let directory = target.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        } catch {
            throw StudioError.from(error, location: directory)
        }

        let tempURL = directory.appendingPathComponent(
            ".\(target.lastPathComponent)\(tempMarker)\(UUID().uuidString)")

        let fd = open(tempURL.path, O_WRONLY | O_CREAT | O_EXCL, permissions)
        if fd < 0 { throw posixError(errno, location: tempURL) }

        var shouldCleanUp = true
        defer {
            if shouldCleanUp { unlink(tempURL.path) }
        }

        do {
            try writeAll(data, to: fd)
            try flush(fd)
        } catch {
            close(fd)
            throw error
        }
        if close(fd) != 0 { throw posixError(errno, location: tempURL) }

        if rename(tempURL.path, target.path) != 0 {
            throw posixError(errno, location: target)
        }
        shouldCleanUp = false

        syncDirectory(directory)
    }

    /// Removes leftover temporary files for any target in `directory` (after a crash).
    @discardableResult
    static func cleanLeftoverTempFiles(in directory: URL) -> Int {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return 0 }
        var removed = 0
        for name in names where name.hasPrefix(".") && name.contains(tempMarker) {
            if (try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))) != nil {
                removed += 1
            }
        }
        return removed
    }

    // MARK: Helpers

    private static func writeAll(_ data: Data, to fd: Int32) throws {
        try data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw posixError(errno, location: nil)
                }
                offset += written
            }
        }
    }

    /// `F_FULLFSYNC` asks the drive to flush its cache; fall back to `fsync` where unsupported.
    private static func flush(_ fd: Int32) throws {
        if fcntl(fd, F_FULLFSYNC) == -1 {
            if fsync(fd) != 0 { throw posixError(errno, location: nil) }
        }
    }

    private static func syncDirectory(_ directory: URL) {
        let fd = open(directory.path, O_RDONLY)
        guard fd >= 0 else { return }
        _ = fsync(fd)
        close(fd)
    }

    private static func posixError(_ code: Int32, location: URL?) -> StudioError {
        let error = POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        return StudioError.from(error, location: location)
    }
}
