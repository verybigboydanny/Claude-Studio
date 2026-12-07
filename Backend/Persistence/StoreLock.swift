import Foundation
import Darwin

/// Advisory lock so only one Studio process writes the store. A second process gets `nil`
/// from `tryAcquire` and must treat the store as read-only (writes throw `.storageUnavailable`).
/// The lock is released when the object is deallocated or the process exits.
final class StoreLock: @unchecked Sendable {
    private let fd: Int32

    private init(fd: Int32) { self.fd = fd }

    deinit {
        flock(fd, LOCK_UN)
        close(fd)
    }

    /// Returns the lock, or `nil` if another holder (process or open file description) has it.
    static func tryAcquire(at url: URL) throws -> StoreLock? {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        } catch {
            throw StudioError.from(error, location: url.deletingLastPathComponent())
        }

        let fd = open(url.path, O_RDWR | O_CREAT, 0o600)
        if fd < 0 {
            throw StudioError.from(POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO), location: url)
        }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            let code = errno
            close(fd)
            if code == EWOULDBLOCK { return nil }
            throw StudioError.from(POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO), location: url)
        }
        return StoreLock(fd: fd)
    }
}
